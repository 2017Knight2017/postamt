defmodule PhoenixApp.Game.Room do
  @moduledoc """
  One process per room: lobby settings, the 10 s start countdown, the 20 Hz tick,
  and the bridge between player inputs, the physics service and `Match`.
  """
  use GenServer, restart: :temporary
  require Logger

  alias PhoenixApp.Game.Match
  alias PhoenixApp.Physics

  @tick_ms 50
  @max_queue 3
  @default_settings %{
    duration_ms: 180_000,
    max_players: 4,
    map: "test.map",
    difficulty_min: 1,
    difficulty_max: 4,
    # seconds an order of each difficulty level lives (a start value of the design document)
    time_1: 60,
    time_2: 75,
    time_3: 90,
    time_4: 100,
    public: false
  }
  @private_events ~w(blocked weighed inspect_open choose_open damaged)a

  ## API ---------------------------------------------------------------------------

  def start_link(opts) do
    code = Keyword.fetch!(opts, :code)
    GenServer.start_link(__MODULE__, opts, name: via(code))
  end

  def via(code), do: {:via, Registry, {PhoenixApp.RoomRegistry, code}}

  def join(code, pid, nick, appearance, channel_pid, user_id \\ nil),
    do: call(code, {:join, pid, nick, appearance, channel_pid, user_id})

  def leave(code, pid), do: cast(code, {:leave, pid})
  def info(code), do: call(code, :info)
  def input(code, pid, cmd), do: cast(code, {:input, pid, cmd})
  def e_down(code, pid), do: cast(code, {:e_down, pid})
  def e_up(code, pid), do: cast(code, {:e_up, pid})
  def choice(code, pid, c), do: cast(code, {:choice, pid, c})
  def index(code, pid, i), do: cast(code, {:index, pid, i})
  def pick(code, pid, c), do: cast(code, {:pick, pid, c})
  def station(code, pid, pos, action, args), do: cast(code, {:station, pid, pos, action, args})
  def inspect_hand(code, pid), do: cast(code, {:inspect_hand, pid})
  def put_down(code, pid), do: cast(code, {:put_down, pid})
  def pickup(code, pid, pos), do: cast(code, {:pickup, pid, pos})
  def inspect_close(code, pid), do: cast(code, {:inspect_close, pid})
  def start_match(code, pid), do: call(code, {:start, pid})
  def cancel_start(code, pid), do: call(code, {:cancel_start, pid})
  def update_settings(code, pid, params), do: call(code, {:settings, pid, params})
  def back_to_lobby(code, pid), do: call(code, {:back_to_lobby, pid})

  defp countdown_ms, do: Application.get_env(:phoenix_app, :countdown_ms, 10_000)

  defp call(code, msg) do
    GenServer.call(via(code), msg, 5_000)
  catch
    :exit, {:noproc, _} -> {:error, :no_such_room}
    :exit, reason -> {:error, {:unavailable, reason}}
  end

  defp cast(code, msg), do: GenServer.cast(via(code), msg)

  ## Server ----------------------------------------------------------------------------

  @impl true
  def init(opts) do
    code = Keyword.fetch!(opts, :code)

    state = %{
      code: code,
      owner: Keyword.fetch!(opts, :owner),
      settings: @default_settings,
      phase: :lobby,
      players: %{},
      order: [],
      queues: %{},
      acks: %{},
      # player id -> account id (guests absent); kept after leaving so early leavers still score
      users: %{},
      match: nil,
      map_info: nil,
      # physics world handle (Rust resource for the NIF, room code for the legacy service)
      world: nil,
      countdown_ends: nil,
      tick_n: 0,
      started_at: nil,
      topic: "room:" <> code
    }

    # a room nobody ever joins disappears
    Process.send_after(self(), :stop_empty, 30_000)

    case load_map(state, @default_settings) do
      {:ok, map_info} ->
        {:ok, %{state | map_info: map_info}, {:continue, :create_physics}}

      {:error, reason} ->
        {:stop, {:map_unavailable, reason}}
    end
  end

  @impl true
  def handle_continue(:create_physics, state) do
    case create_physics_room(state) do
      {:ok, world} -> {:noreply, %{state | world: world}}
      {:error, reason} -> {:stop, {:physics_unavailable, reason}, state}
    end
  end

  @impl true
  def handle_call({:join, pid, nick, appearance, channel_pid, user_id}, _from, state) do
    cond do
      state.phase in [:playing, :finished] ->
        {:reply, {:error, :match_in_progress}, state}

      Map.has_key?(state.players, pid) ->
        {:reply, {:error, :already_joined}, state}

      map_size(state.players) >= state.settings.max_players ->
        {:reply, {:error, :room_full}, state}

      true ->
        case Physics.add_player(state.world, pid) do
          {:ok, pos} ->
            ref = Process.monitor(channel_pid)
            meta = %{nick: nick, appearance: appearance, channel: channel_pid, ref: ref, pos: pos}

            state = %{
              state
              | players: Map.put(state.players, pid, meta),
                order: state.order ++ [pid],
                users: if(user_id, do: Map.put(state.users, pid, user_id), else: state.users)
            }

            state = ensure_ticking(state)
            broadcast(state, "lobby", lobby_payload(state))
            {:reply, {:ok, join_info(state)}, state}

          other ->
            Logger.warning("add_player failed: #{inspect(other)}")
            {:reply, {:error, :physics_unavailable}, state}
        end
    end
  end

  def handle_call(:info, _from, state) do
    {:reply,
     {:ok,
      %{
        code: state.code,
        phase: state.phase,
        players: map_size(state.players),
        settings: state.settings,
        public: state.settings.public
      }}, state}
  end

  def handle_call({:start, pid}, _from, state) do
    cond do
      pid != state.owner ->
        {:reply, {:error, :not_owner}, state}

      state.phase != :lobby ->
        {:reply, {:error, :bad_phase}, state}

      state.players == %{} ->
        {:reply, {:error, :no_players}, state}

      true ->
        ends = System.monotonic_time(:millisecond) + countdown_ms()
        Process.send_after(self(), {:countdown_done, ends}, countdown_ms())
        state = %{state | phase: :countdown, countdown_ends: ends}
        broadcast(state, "countdown", %{ms: countdown_ms()})
        {:reply, :ok, state}
    end
  end

  def handle_call({:cancel_start, pid}, _from, state) do
    cond do
      pid != state.owner ->
        {:reply, {:error, :not_owner}, state}

      state.phase != :countdown ->
        {:reply, {:error, :bad_phase}, state}

      true ->
        state = %{state | phase: :lobby, countdown_ends: nil}
        broadcast(state, "countdown_cancelled", %{})
        {:reply, :ok, state}
    end
  end

  def handle_call({:settings, pid, params}, _from, state) do
    cond do
      pid != state.owner ->
        {:reply, {:error, :not_owner}, state}

      state.phase != :lobby ->
        {:reply, {:error, :bad_phase}, state}

      true ->
        with {:ok, settings} <- validate_settings(params, state),
             {:ok, map_info} <- load_map(state, settings) do
          map_changed? =
            settings.map != state.settings.map or
              settings.max_players != state.settings.max_players

          state = %{state | settings: settings, map_info: map_info}
          state = if map_changed?, do: respawn_all(state), else: state
          broadcast(state, "lobby", lobby_payload(state))
          {:reply, {:ok, lobby_payload(state)}, state}
        else
          {:error, reason} -> {:reply, {:error, reason}, state}
        end
    end
  end

  def handle_call({:back_to_lobby, pid}, _from, state) do
    cond do
      state.phase != :finished ->
        {:reply, {:error, :bad_phase}, state}

      not Map.has_key?(state.players, pid) ->
        {:reply, {:error, :not_in_room}, state}

      true ->
        # the first player to return resets the room for everyone still here
        state = %{state | phase: :lobby, match: nil, queues: %{}}
        state = respawn_all(state)
        broadcast(state, "lobby", lobby_payload(state))
        {:reply, :ok, state}
    end
  end

  @impl true
  def handle_cast({:leave, pid}, state), do: {:noreply, remove_player(state, pid)}

  def handle_cast({:input, pid, cmd}, state) do
    case state.players do
      %{^pid => _} ->
        q = Map.get(state.queues, pid, [])
        # at most one command is consumed per tick; keep the newest few if the client is ahead
        q = Enum.take(q ++ [cmd], -@max_queue)
        {:noreply, %{state | queues: Map.put(state.queues, pid, q)}}

      _ ->
        {:noreply, state}
    end
  end

  def handle_cast({:e_down, pid}, state),
    do: {:noreply, with_match(state, &Match.e_down(&1, pid))}

  def handle_cast({:e_up, pid}, state), do: {:noreply, with_match(state, &Match.e_up(&1, pid))}

  def handle_cast({:choice, pid, c}, state),
    do: {:noreply, with_match(state, &Match.set_choice(&1, pid, c))}

  def handle_cast({:station, pid, pos, action, args}, state),
    do: {:noreply, with_match(state, &Match.station_action(&1, pid, pos, action, args))}

  def handle_cast({:inspect_hand, pid}, state),
    do: {:noreply, with_match(state, &Match.inspect_hand(&1, pid))}

  def handle_cast({:pickup, pid, pos}, state),
    do: {:noreply, with_match(state, &Match.pickup_floor(&1, pid, pos))}

  def handle_cast({:put_down, pid}, state),
    do: {:noreply, with_match(state, &Match.put_down(&1, pid))}

  def handle_cast({:pick, pid, c}, state),
    do: {:noreply, with_match(state, &Match.pick_item(&1, pid, c))}

  def handle_cast({:index, pid, i}, state),
    do: {:noreply, with_match(state, &Match.set_index(&1, pid, i))}

  def handle_cast({:inspect_close, pid}, state),
    do: {:noreply, with_match(state, &Match.close_inspect(&1, pid))}

  @impl true
  def handle_info({:countdown_done, ends}, %{phase: :countdown, countdown_ends: ends} = state) do
    {:noreply, begin_match(state)}
  end

  def handle_info({:countdown_done, _stale}, state), do: {:noreply, state}

  def handle_info(:tick, state), do: {:noreply, tick(state)}

  def handle_info(:stop_empty, %{players: players} = state) when map_size(players) == 0,
    do: {:stop, :normal, state}

  def handle_info({:DOWN, _ref, :process, pid, _}, state) do
    case Enum.find(state.players, fn {_, m} -> m.channel == pid end) do
      {player, _} -> {:noreply, remove_player(state, player)}
      nil -> {:noreply, state}
    end
  end

  def handle_info(_msg, state), do: {:noreply, state}

  ## Match lifecycle ---------------------------------------------------------------------

  defp begin_match(state) do
    state = respawn_all(state)

    stations = state.map_info["stations"]

    match =
      Match.new(stations,
        seed: :erlang.unique_integer([:positive]),
        duration_ms: state.settings.duration_ms,
        difficulty: {state.settings.difficulty_min, state.settings.difficulty_max},
        base_times: Map.new(1..4, &{&1, Map.fetch!(state.settings, :"time_#{&1}") * 1000}),
        map_info: state.map_info
      )

    match =
      Enum.reduce(state.order, match, fn pid, acc ->
        meta = state.players[pid]
        pos = meta.pos
        Match.add_player(acc, pid, meta.nick, meta.appearance, {pos["x"], pos["y"]})
      end)

    state = %{
      state
      | phase: :playing,
        match: match,
        countdown_ends: nil,
        acks: %{},
        users: Map.take(state.users, state.order)
    }

    broadcast(state, "match_started", %{duration_ms: state.settings.duration_ms})
    state
  end

  defp finish_match(state) do
    ranking = Match.ranking(state.match)
    state = %{state | phase: :finished}
    broadcast(state, "match_over", %{ranking: ranking})
    record_scores(state, ranking)
    state
  end

  # Persist account scores off the room process: a slow database must not stall the 20 Hz tick.
  defp record_scores(%{users: users}, _ranking) when map_size(users) == 0, do: :ok

  defp record_scores(state, ranking) do
    {code, settings, users} = {state.code, state.settings, state.users}

    Task.Supervisor.start_child(PhoenixApp.TaskSupervisor, fn ->
      case PhoenixApp.Accounts.record_match(code, settings, ranking, users) do
        {:ok, _totals} ->
          PhoenixApp.Online.refresh()

        {:error, reason} ->
          require Logger
          Logger.error("record_match failed for #{code}: #{inspect(reason)}")
      end
    end)

    :ok
  end

  defp remove_player(state, pid) do
    case state.players[pid] do
      nil ->
        state

      meta ->
        Process.demonitor(meta.ref, [:flush])
        Physics.remove_player(state.world, pid)
        match = if state.match, do: Match.remove_player(state.match, pid), else: nil
        players = Map.delete(state.players, pid)

        state = %{
          state
          | players: players,
            order: List.delete(state.order, pid),
            match: match,
            queues: Map.delete(state.queues, pid)
        }

        cond do
          players == %{} ->
            Physics.destroy(state.world)
            # no one left: the room is deleted
            send(self(), :stop_empty)
            state

          pid == state.owner ->
            # ownership passes to a random remaining player
            new_owner = Enum.random(state.order)
            state = %{state | owner: new_owner}
            broadcast(state, "lobby", lobby_payload(state))
            state

          true ->
            broadcast(state, "lobby", lobby_payload(state))
            state
        end
    end
  end

  ## Tick -------------------------------------------------------------------------------------

  defp ensure_ticking(%{tick_n: 0} = state) do
    now = System.monotonic_time(:millisecond)
    Process.send_after(self(), :tick, @tick_ms)
    %{state | tick_n: 1, started_at: now}
  end

  defp ensure_ticking(state), do: state

  defp tick(%{players: players} = state) when map_size(players) == 0, do: %{state | tick_n: 0}

  defp tick(state) do
    state = step_world(state)
    schedule_next(state)
  end

  defp schedule_next(state) do
    due = state.started_at + state.tick_n * @tick_ms
    delay = max(due - System.monotonic_time(:millisecond), 0)
    Process.send_after(self(), :tick, delay)
    %{state | tick_n: state.tick_n + 1}
  end

  defp step_world(state) do
    {inputs, queues} = take_inputs(state)

    case Physics.step(state.world, inputs) do
      {:ok, %{players: players, events: events}} ->
        acks = Map.new(players, &{&1["player"], &1["ack"]})
        state = %{state | queues: queues, acks: acks}
        state = update_positions(state, players)
        advance(state, players, events)

      other ->
        Logger.warning("physics step failed: #{inspect(other)}")
        %{state | queues: queues}
    end
  end

  defp advance(%{phase: :playing, match: match} = state, players, events) do
    match = match |> Match.put_positions(players) |> Match.apply_physics_events(events)
    {match, match_events} = Match.tick(match)
    state = %{state | match: match}
    publish(state, match_events)
    if Match.finished?(match), do: finish_match(state), else: state
  end

  defp advance(state, players, _events) do
    broadcast(state, "state", %{
      t: 0,
      players: Enum.map(players, &lobby_body(&1, state)),
      acks: state.acks
    })

    state
  end

  defp publish(state, events) do
    snap = Match.snapshot(state.match)
    broadcast(state, "state", Map.put(snap, :acks, state.acks))

    {private, public} = Enum.split_with(events, &(&1.kind in @private_events))
    if public != [], do: broadcast(state, "events", %{events: public})

    for ev <- private,
        meta = state.players[ev.player],
        do: send(meta.channel, {:private_event, ev})

    for %{kind: :inspect_open, player: pid} <- private,
        meta = state.players[pid],
        payload = Match.inspect_payload(state.match, pid),
        do: send(meta.channel, {:inspect, payload})
  end

  # frozen while inspecting: movement and dash are ignored
  defp take_inputs(state) do
    Enum.reduce(state.order, {[], state.queues}, fn pid, {acc, queues} ->
      case Map.get(queues, pid, []) do
        [] ->
          {acc, queues}

        [cmd | rest] ->
          cmd =
            if frozen?(state, pid),
              do: %{cmd | "dx" => 0.0, "dy" => 0.0, "dash" => false},
              else: cmd

          {[Map.put(cmd, "player", pid) | acc], Map.put(queues, pid, rest)}
      end
    end)
  end

  defp frozen?(%{match: nil}, _), do: false
  defp frozen?(%{match: m}, pid), do: match?(%{inspecting: i} when not is_nil(i), m.players[pid])

  defp update_positions(state, players) do
    by_id = Map.new(players, &{&1["player"], &1})

    updated =
      Map.new(state.players, fn {pid, meta} ->
        {pid, %{meta | pos: Map.get(by_id, pid, meta.pos)}}
      end)

    %{state | players: updated}
  end

  ## Helpers ------------------------------------------------------------------------------------

  defp with_match(%{match: nil} = state, _fun), do: state
  defp with_match(%{phase: :playing} = state, fun), do: %{state | match: fun.(state.match)}
  defp with_match(state, _fun), do: state

  defp respawn_all(state) do
    if state.world, do: Physics.destroy(state.world)
    {:ok, world} = create_physics_room(state)

    players =
      Enum.reduce(state.order, state.players, fn pid, acc ->
        {:ok, pos} = Physics.add_player(world, pid)
        Map.update!(acc, pid, &%{&1 | pos: pos})
      end)

    %{state | world: world, players: players, acks: %{}, queues: %{}}
  end

  defp create_physics_room(state) do
    Physics.new_world(
      state.code,
      read_map!(state.settings.map),
      state.settings.max_players,
      :erlang.unique_integer([:positive])
    )
  end

  defp load_map(_state, settings) do
    with {:ok, text} <- read_map(settings.map) do
      Physics.load_map(text, settings.max_players)
    end
  end

  @maps_dir "priv/maps"

  def available_maps do
    dir = Application.app_dir(:phoenix_app, @maps_dir)

    case File.ls(dir) do
      {:ok, files} -> files |> Enum.filter(&String.ends_with?(&1, ".map")) |> Enum.sort()
      _ -> []
    end
  end

  defp read_map(name) do
    if name in available_maps(),
      do: File.read(Path.join(Application.app_dir(:phoenix_app, @maps_dir), name)),
      else: {:error, :unknown_map}
  end

  defp read_map!(name) do
    {:ok, text} = read_map(name)
    text
  end

  defp validate_settings(params, state) do
    cur = state.settings

    s = %{
      duration_ms: int(params["duration_ms"], cur.duration_ms),
      max_players: int(params["max_players"], cur.max_players),
      map: params["map"] || cur.map,
      difficulty_min: int(params["difficulty_min"], cur.difficulty_min),
      difficulty_max: int(params["difficulty_max"], cur.difficulty_max),
      time_1: int(params["time_1"], cur.time_1),
      time_2: int(params["time_2"], cur.time_2),
      time_3: int(params["time_3"], cur.time_3),
      time_4: int(params["time_4"], cur.time_4),
      public: if(is_boolean(params["public"]), do: params["public"], else: cur.public)
    }

    cond do
      s.duration_ms not in 30_000..1_800_000 ->
        {:error, :bad_duration}

      s.max_players not in 1..16 ->
        {:error, :bad_max_players}

      s.max_players < map_size(state.players) ->
        {:error, :fewer_than_current_players}

      s.difficulty_min not in 1..4 or s.difficulty_max not in 1..4 or
          s.difficulty_min > s.difficulty_max ->
        {:error, :bad_difficulty}

      Enum.any?([s.time_1, s.time_2, s.time_3, s.time_4], &(&1 not in 10..600)) ->
        {:error, :bad_order_time}

      s.map not in available_maps() ->
        {:error, :unknown_map}

      true ->
        {:ok, s}
    end
  end

  defp int(v, _) when is_integer(v), do: v
  defp int(_, default), do: default

  defp lobby_payload(state) do
    %{
      code: state.code,
      owner: state.owner,
      settings: state.settings,
      maps: available_maps(),
      players:
        for(
          pid <- state.order,
          do: %{id: pid, nick: state.players[pid].nick, appearance: state.players[pid].appearance}
        )
    }
  end

  defp join_info(state) do
    Map.merge(lobby_payload(state), %{
      phase: state.phase,
      map: Map.take(state.map_info, ["rows", "width", "height", "inside", "stations"]),
      bodies: Enum.map(state.order, &lobby_body(state.players[&1].pos, state))
    })
  end

  defp lobby_body(pos, state) do
    meta = state.players[pos["player"]] || %{}
    Map.merge(pos, %{"nick" => meta[:nick], "appearance" => meta[:appearance]})
  end

  defp broadcast(state, event, payload),
    do: PhoenixAppWeb.Endpoint.broadcast(state.topic, event, payload)
end
