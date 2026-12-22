defmodule PhoenixApp.Online do
  @moduledoc """
  Lobby leaderboard of the accounts that are online right now.

  Who is online comes from `PhoenixAppWeb.Presence` (topic `"online"`, key = user id).
  Lifetime points come from Postgres: one `WHERE id IN (...) ORDER BY total_points DESC
  LIMIT 10` query. The result is cached in ETS for `@ttl` ms and for as long as the set
  of online accounts is unchanged; a finished match drops the cache. Changes are
  coalesced and pushed to the lobby through PubSub.
  """
  use GenServer
  require Logger

  alias PhoenixApp.Accounts
  alias PhoenixAppWeb.Presence

  @topic "online"
  @table __MODULE__
  @ttl 4_000
  @top 10
  @broadcast_delay 300

  def start_link(_), do: GenServer.start_link(__MODULE__, :ok, name: __MODULE__)

  @doc "Mark the calling channel process as online for this account."
  def track(%{id: id}, pid \\ self()) do
    case Presence.track(pid, @topic, Integer.to_string(id), %{}) do
      {:ok, _} -> :ok
      {:error, {:already_tracked, _, _, _}} -> :ok
      other -> other
    end
  end

  @doc "Lifetime points changed (after a match): drop the cache and push a fresh board."
  def refresh, do: GenServer.cast(__MODULE__, :refresh)

  @doc "Top-10 online accounts by lifetime points: `[%{place, nick, points}]`."
  def leaderboard do
    ids = online_ids()
    now = System.monotonic_time(:millisecond)

    case :ets.lookup(@table, :board) do
      [{:board, ^ids, expires, rows}] when expires > now -> rows
      _ -> GenServer.call(__MODULE__, {:compute, ids})
    end
  end

  defp online_ids do
    @topic |> Presence.list() |> Map.keys() |> Enum.map(&String.to_integer/1) |> Enum.sort()
  end

  ## Server

  @impl true
  def init(:ok) do
    :ets.new(@table, [:named_table, :public, read_concurrency: true])
    Phoenix.PubSub.subscribe(PhoenixApp.PubSub, @topic)
    {:ok, %{pending: false}}
  end

  @impl true
  def handle_call({:compute, ids}, _from, state), do: {:reply, board(ids), state}

  @impl true
  def handle_cast(:refresh, state) do
    :ets.delete(@table, :board)
    {:noreply, schedule(state)}
  end

  @impl true
  def handle_info(%Phoenix.Socket.Broadcast{event: "presence_diff"}, state),
    do: {:noreply, schedule(state)}

  def handle_info(:broadcast, state) do
    PhoenixAppWeb.Endpoint.broadcast("lobby", "leaderboard", %{rows: board(online_ids())})
    {:noreply, %{state | pending: false}}
  end

  def handle_info(_, state), do: {:noreply, state}

  # runs inside the server, so concurrent callers never query the database twice for one change
  defp board(ids) do
    now = System.monotonic_time(:millisecond)

    case :ets.lookup(@table, :board) do
      [{:board, ^ids, expires, rows}] when expires > now ->
        rows

      _ ->
        rows = query_board(ids)
        if rows, do: :ets.insert(@table, {:board, ids, now + @ttl, rows})
        rows || []
    end
  end

  # A database hiccup must not take the presence cache down with it: show an empty board
  # for now and try again on the next change.
  defp query_board(ids) do
    ids
    |> Accounts.top_by_points(@top)
    |> Enum.with_index(1)
    |> Enum.map(fn {u, place} -> %{place: place, nick: u.nick, points: u.total_points} end)
  rescue
    e ->
      Logger.warning("leaderboard query failed: #{Exception.message(e)}")
      nil
  end

  # coalesce bursts of changes into one push
  defp schedule(%{pending: true} = state), do: state

  defp schedule(state) do
    Process.send_after(self(), :broadcast, @broadcast_delay)
    %{state | pending: true}
  end
end
