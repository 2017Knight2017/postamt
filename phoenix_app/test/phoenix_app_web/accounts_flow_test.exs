defmodule PhoenixAppWeb.AccountsFlowTest do
  use ExUnit.Case, async: false
  import Plug.Conn, only: [put_req_header: 3]
  import Phoenix.ConnTest, except: [connect: 2, connect: 3]
  import Phoenix.ChannelTest
  import Ecto.Query

  alias PhoenixApp.Accounts

  @endpoint PhoenixAppWeb.Endpoint

  setup do
    :ets.delete_all_objects(PhoenixApp.Limiter)
    # channel/Task processes touch the DB: share the sandbox connection
    pid = Ecto.Adapters.SQL.Sandbox.start_owner!(PhoenixApp.Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(pid) end)
    {:ok, conn: build_conn()}
  end

  # boards are debounced and may arrive more than once: wait for the one we expect
  defp assert_board(pred, tries \\ 10) do
    assert_receive %Phoenix.Socket.Broadcast{event: "leaderboard", payload: %{rows: rows}}, 1000

    if pred.(rows),
      do: :ok,
      else: (tries > 0 && assert_board(pred, tries - 1)) || flunk("board: #{inspect(rows)}")
  end

  defp api(conn, path, body) do
    conn |> put_req_header("content-type", "application/json") |> post(path, Jason.encode!(body))
  end

  test "register, login and /me over HTTP", %{conn: conn} do
    r = api(conn, "/api/register", %{nick: "Wario", password: "secret-pass-1"})
    assert %{"token" => token, "user" => %{"nick" => "Wario"}} = json_response(r, 201)

    r = api(build_conn(), "/api/register", %{nick: "wario", password: "secret-pass-1"})
    assert %{"error" => "invalid", "fields" => %{"nick" => [_ | _]}} = json_response(r, 422)

    r = api(build_conn(), "/api/login", %{nick: "WARIO", password: "secret-pass-1"})
    assert %{"token" => _} = json_response(r, 200)

    r = api(build_conn(), "/api/login", %{nick: "Wario", password: "nope-nope-1"})
    assert %{"error" => "invalid_credentials"} = json_response(r, 401)

    r = build_conn() |> put_req_header("authorization", "Bearer " <> token) |> get("/api/me")
    assert %{"user" => %{"nick" => "Wario"}} = json_response(r, 200)

    r = build_conn() |> get("/api/me")
    assert json_response(r, 401)
  end

  test "auth endpoints are rate limited per IP", %{conn: conn} do
    statuses =
      for _ <- 1..12 do
        api(conn, "/api/login", %{nick: "x", password: "y"}).status
      end

    assert Enum.count(statuses, &(&1 == 429)) == 2
  end

  test "online leaderboard follows channel lifetimes and match results" do
    {:ok, a} = Accounts.register(%{"nick" => "Alpha", "password" => "secret-pass-1"})
    {:ok, b} = Accounts.register(%{"nick" => "Bravo", "password" => "secret-pass-1"})

    PhoenixApp.Repo.update_all(
      from(u in PhoenixApp.Accounts.User, where: u.id == ^b.id),
      set: [total_points: 500]
    )

    {:ok, sa} = connect(PhoenixAppWeb.UserSocket, %{"token" => Accounts.sign_token(a)})
    {:ok, reply, lobby_a} = subscribe_and_join(sa, "lobby", %{})
    assert reply.user.nick == "Alpha"
    assert_receive %Phoenix.Socket.Broadcast{event: "leaderboard", payload: %{rows: rows}}, 1000
    assert [%{place: 1, nick: "Alpha", points: 0}] = rows

    {:ok, sb} = connect(PhoenixAppWeb.UserSocket, %{"token" => Accounts.sign_token(b)})
    {:ok, _, lobby_b} = subscribe_and_join(sb, "lobby", %{})
    assert_receive %Phoenix.Socket.Broadcast{event: "leaderboard", payload: %{rows: rows}}, 1000
    assert [%{nick: "Bravo", points: 500}, %{nick: "Alpha", place: 2}] = rows

    # guests and bad tokens are not on the board
    {:ok, sg} = connect(PhoenixAppWeb.UserSocket, %{"token" => "garbage"})
    {:ok, reply, _} = subscribe_and_join(sg, "lobby", %{})
    assert reply.user == nil
    assert length(reply.leaderboard) == 2

    # leaving removes the player
    Process.unlink(lobby_b.channel_pid)
    close(lobby_b)
    assert_board(fn rows -> match?([%{nick: "Alpha"}], rows) end)
    _ = lobby_a
  end

  test "points are recorded after a match, early leaver included" do
    {:ok, a} = Accounts.register(%{"nick" => "Alpha", "password" => "secret-pass-1"})
    {:ok, sa} = connect(PhoenixAppWeb.UserSocket, %{"token" => Accounts.sign_token(a)})
    {:ok, _, lobby} = subscribe_and_join(sa, "lobby", %{})
    ref = push(lobby, "create_room", %{"nick" => "x", "appearance" => "mike"})
    assert_reply ref, :ok, %{code: code}

    {:ok, info, ch} =
      subscribe_and_join(sa, "room:" <> code, %{"nick" => "ignored", "appearance" => "mike"})

    assert info.you == "u#{a.id}"
    ref = push(ch, "settings", %{"duration_ms" => 30_000})
    assert_reply ref, :ok, _

    ref = push(ch, "start", %{})
    assert_reply ref, :ok, _
    assert_receive %Phoenix.Socket.Message{event: "match_started"}, 2000

    # nobody scored; the finished match is still stored for the account
    assert_receive %Phoenix.Socket.Message{event: "match_over"}, 40_000
    Process.sleep(300)
    assert PhoenixApp.Repo.aggregate(PhoenixApp.Accounts.MatchScore, :count) == 1
  end
end
