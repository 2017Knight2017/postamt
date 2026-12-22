defmodule PhoenixAppWeb.GameFlowTest do
  use ExUnit.Case, async: false
  import Phoenix.ChannelTest

  @endpoint PhoenixAppWeb.Endpoint

  defp connect_player do
    {:ok, socket} = connect(PhoenixAppWeb.UserSocket, %{})
    socket
  end

  defp create_room(socket) do
    {:ok, _, lobby} = subscribe_and_join(socket, "lobby", %{})
    ref = push(lobby, "create_room", %{"nick" => "Owner", "appearance" => "mike"})
    assert_reply ref, :ok, %{code: code}
    code
  end

  defp join_room(socket, code, nick) do
    subscribe_and_join(socket, "room:" <> code, %{"nick" => nick, "appearance" => "zombie"})
  end

  test "lobby validates the nick and finds rooms" do
    socket = connect_player()
    {:ok, _, lobby} = subscribe_and_join(socket, "lobby", %{})

    ref = push(lobby, "create_room", %{"nick" => "", "appearance" => "mike"})
    assert_reply ref, :error, %{reason: "bad_nick"}

    ref = push(lobby, "find_room", %{"code" => "ZZZZZ"})
    assert_reply ref, :error, %{reason: "room_not_found"}

    ref = push(lobby, "find_room", %{"code" => ""})
    assert_reply ref, :error, %{reason: "no_public_rooms"}
  end

  test "join, move with prediction acks, settings are owner-only" do
    owner = connect_player()
    code = create_room(owner)
    assert String.length(code) == 5

    {:ok, info, ch1} = join_room(owner, code, "Owner")
    assert info.settings.max_players == 4
    assert info.settings.map == "test.map"
    assert info.map["stations"]["S"] |> hd() |> Map.take(["x", "y"]) == %{"x" => 8, "y" => 7}

    guest = connect_player()
    {:ok, _, ch2} = join_room(guest, code, "Guest")

    ref = push(ch2, "settings", %{"max_players" => 6})
    assert_reply ref, :error, %{reason: "not_owner"}

    ref = push(ch1, "settings", %{"max_players" => 6})
    assert_reply ref, :ok, %{settings: %{max_players: 6}}

    ref = push(ch1, "settings", %{"duration_ms" => 5})
    assert_reply ref, :error, %{reason: "bad_duration"}

    push(ch1, "input", %{"seq" => 7, "dx" => 1.0, "dy" => 0.0, "dash" => false})
    my_id = info.you

    ack =
      Enum.find_value(1..40, fn _ ->
        assert_push "state", %{acks: acks}, 500
        if acks[my_id] == 7, do: 7
      end)

    assert ack == 7
  end

  test "a full room refuses more players and the match cannot be joined mid-game" do
    owner = connect_player()
    code = create_room(owner)
    {:ok, _, ch1} = join_room(owner, code, "Owner")
    ref = push(ch1, "settings", %{"max_players" => 1})
    assert_reply ref, :ok, _

    assert {:error, %{reason: "room_full"}} = join_room(connect_player(), code, "Late")
  end

  test "owner starts the match after the countdown; orders appear; no hidden data leaks" do
    owner = connect_player()
    code = create_room(owner)
    {:ok, _, ch1} = join_room(owner, code, "Owner")

    ref = push(ch1, "start", %{})
    assert_reply ref, :ok
    assert_broadcast "countdown", %{ms: 200}
    assert_broadcast "match_started", %{duration_ms: 180_000}, 2_000

    snap =
      Enum.find_value(1..40, fn _ ->
        assert_push "state", %{orders: orders} = s, 1_000
        if orders != [], do: s
      end)

    assert [order | _] = snap.orders
    assert order.level in 1..4
    assert order.remaining_ms > 0
    # parcels/items on the public snapshot never carry hidden parameters
    refute inspect(snap) =~ "weight:"
    refute inspect(snap) =~ "damaged"

    assert {:error, %{reason: "match_in_progress"}} = join_room(connect_player(), code, "Late")
  end

  test "cancelling the countdown returns to the lobby" do
    owner = connect_player()
    code = create_room(owner)
    {:ok, _, ch1} = join_room(owner, code, "Owner")
    ref = push(ch1, "start", %{})
    assert_reply ref, :ok
    ref = push(ch1, "cancel_start", %{})
    assert_reply ref, :ok
    assert_broadcast "countdown_cancelled", %{}
    refute_broadcast "match_started", %{}, 500
  end

  test "owner leaving hands ownership to the remaining player; last leaver deletes the room" do
    owner = connect_player()
    code = create_room(owner)
    {:ok, info, ch1} = join_room(owner, code, "Owner")
    guest = connect_player()
    {:ok, ginfo, ch2} = join_room(guest, code, "Guest")

    guest_id = ginfo.you
    refute guest_id == info.you

    Process.unlink(ch1.channel_pid)
    close(ch1)
    assert_broadcast "lobby", %{owner: ^guest_id}, 1_000

    # the guest is the last one; once they leave the room process stops
    assert PhoenixApp.Game.Rooms.exists?(code)
    Process.unlink(ch2.channel_pid)
    close(ch2)
    wait_until(fn -> not PhoenixApp.Game.Rooms.exists?(code) end)
  end

  defp wait_until(fun, tries \\ 40) do
    cond do
      fun.() ->
        :ok

      tries == 0 ->
        flunk("condition not reached")

      true ->
        Process.sleep(50)
        wait_until(fun, tries - 1)
    end
  end
end
