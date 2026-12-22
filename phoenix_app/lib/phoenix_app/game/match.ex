defmodule PhoenixApp.Game.Match do
  @moduledoc """
  Authoritative, pure match state: orders, items, stations, scores, rules and
  sabotage (design document, "Ход матча"). No processes, no I/O, no wall clock:
  time is `now_ms` of the match clock advanced by `tick/2`, randomness comes from
  the seeded `:rand` state kept inside the struct. `PhoenixApp.Game.Room` drives
  it and talks to the physics service.

  Positions of bodies are owned by the physics service; the room copies them in
  through `put_positions/2` before each `tick/2`.
  """

  alias PhoenixApp.Game.Orders

  @tick_ms 50
  @hold_work_ms 300
  @stock_cap 3
  @stock_regen_ms 10_000
  @inspect_ms Orders.op_ms().inspect
  @give_range 1.3

  @station_kinds ~w(boxes packing scale label scanner outlet trash counter)a
  @work_kinds ~w(packing scale label scanner)a
  @kind_by_char %{
    "B" => :boxes,
    "P" => :packing,
    "W" => :scale,
    "L" => :label,
    "S" => :scanner,
    "O" => :outlet,
    "M" => :trash,
    "C" => :counter
  }

  defstruct [
    :rng,
    :duration_ms,
    :difficulty,
    # level => time for an order in ms (room setting); missing = the level's default
    base_times: %{},
    floor: MapSet.new(),
    stations: %{},
    players: %{},
    items: %{},
    orders: %{},
    now: 0,
    next_id: 1,
    next_order_at: 0,
    phase: :playing,
    events: []
  ]

  def tick_ms, do: @tick_ms
  def station_kinds, do: @station_kinds

  ## Construction ---------------------------------------------------------

  @doc """
  `stations` is the `stations` object from the physics `load_map` reply
  (string keys, e.g. `%{"C" => [%{"x" => 4, "y" => 3, "access" => [[6, 3]]}]}`).
  """
  def new(stations, opts) do
    seed = Keyword.get(opts, :seed, 1)

    st =
      for {ch, list} <- stations, kind = @kind_by_char[ch], s <- list, into: %{} do
        {{s["x"], s["y"]},
         %{kind: kind, slot: [], progress: 0, worker: nil, stock: initial_stock(kind), regen: 0}}
      end

    %__MODULE__{
      floor: floor_set(Keyword.get(opts, :map_info)),
      rng: :rand.seed_s(:exsss, seed),
      duration_ms: Keyword.get(opts, :duration_ms, 180_000),
      difficulty: Keyword.get(opts, :difficulty, {1, 4}),
      base_times: Keyword.get(opts, :base_times, %{}),
      stations: st
    }
  end

  # Walkable cells from the physics `load_map` reply (`rows` + `inside`).
  defp floor_set(nil), do: nil

  defp floor_set(%{"rows" => rows, "inside" => inside}) do
    for {row, y} <- Enum.with_index(rows),
        {ch, x} <- Enum.with_index(String.graphemes(row)),
        ch == "_" and Enum.at(Enum.at(inside, y), x),
        into: MapSet.new(),
        do: {x, y}
  end

  defp initial_stock(:boxes),
    do: %{envelope: @stock_cap, s: @stock_cap, m: @stock_cap, l: @stock_cap, film: @stock_cap}

  defp initial_stock(_), do: nil

  def add_player(m, id, nick, appearance, {x, y}) do
    p = %{
      id: id,
      nick: nick,
      appearance: appearance,
      x: x,
      y: y,
      vx: 0.0,
      vy: 0.0,
      fx: 0.0,
      fy: 1.0,
      hand: nil,
      score: 0,
      streak: 0,
      clean: 0,
      errors: 0,
      trashed: 0,
      left: false,
      e_down_at: nil,
      holding: false,
      inspecting: nil,
      choice: :s,
      index: nil,
      index_ok: false,
      work_at: nil,
      stun: 0.0,
      dash_cd: 0.0,
      dash_left: 0.0
    }

    %{m | players: Map.put(m.players, id, p)}
  end

  @doc "Player leaves: score is frozen, body disappears, held item stays on the cell where they stood."
  def remove_player(m, id) do
    case m.players[id] do
      nil ->
        m

      p ->
        m = drop_hand_item(m, p)
        m = abort_work(m, id)

        put_in(m.players[id], %{
          p
          | left: true,
            hand: nil,
            holding: false,
            inspecting: nil,
            e_down_at: nil
        })
    end
  end

  def active_players(m), do: m.players |> Map.values() |> Enum.reject(& &1.left)

  ## Positions from physics -----------------------------------------------

  def put_positions(m, list) do
    Enum.reduce(list, m, fn s, acc ->
      case acc.players[s["player"]] do
        nil ->
          acc

        %{left: true} ->
          acc

        p ->
          p = %{
            p
            | x: s["x"],
              y: s["y"],
              vx: s["vx"],
              vy: s["vy"],
              stun: s["stun"] || 0.0,
              dash_cd: s["dash_cd"] || 0.0
          }

          # facing is owned by physics (last non-zero input)
          p = %{p | fx: s["fx"] || p.fx, fy: s["fy"] || p.fy}
          put_in(acc.players[p.id], p)
      end
    end)
  end

  @doc "Strong collision or being bumped: the held item may fall; fragile contents get damaged."
  def apply_physics_events(m, events) do
    Enum.reduce(events, m, fn
      %{"kind" => "bump", "b" => pid}, acc ->
        case acc.players[pid] do
          %{hand: h} = p when not is_nil(h) ->
            {r, acc} = rand_uniform(acc)
            if r < 0.5, do: fall(acc, p, :bump), else: acc

          _ ->
            acc
        end

      %{"kind" => "strong_hit", "player" => pid}, acc ->
        case acc.players[pid] do
          %{hand: h} = p when not is_nil(h) -> damage_item(acc, h, p.id, :hit)
          _ -> acc
        end

      _, acc ->
        acc
    end)
  end

  ## Main tick -------------------------------------------------------------

  @doc "Advance the match clock by one tick; returns `{match, events}` (events are one-shot, for broadcast)."
  def tick(%{phase: :finished} = m), do: {m, []}

  def tick(m) do
    # events emitted since the last tick (taps, hits) are kept and published with this one
    m = %{m | now: m.now + @tick_ms}

    m =
      m
      |> regen_stock()
      |> spawn_orders()
      |> expire_orders()
      |> progress_work()
      |> check_inspect()

    m = if m.now >= m.duration_ms, do: %{m | phase: :finished}, else: m
    {%{m | events: []}, Enum.reverse(m.events)}
  end

  def finished?(m), do: m.phase == :finished

  defp emit(m, ev), do: %{m | events: [ev | m.events]}

  ## Orders ------------------------------------------------------------------

  defp spawn_orders(m) do
    n = length(active_players(m))

    if n == 0 or m.now < m.next_order_at do
      m
    else
      fraction = m.now / m.duration_ms
      {_name, base, urgent_share} = Orders.phase(fraction)
      interval = Orders.interval_ms(base, n)
      open = Enum.count(m.orders, fn {_, o} -> not o.closed end)
      cap = Orders.max_active(n)

      case free_counters(m) do
        [_ | _] = free when open < cap ->
          {counter, m} = pick(m, free)
          {u, m} = rand_uniform(m)
          {lo, hi} = m.difficulty
          {level, m} = pick(m, Enum.to_list(lo..hi))
          make_order(m, level, u < urgent_share, counter, interval)

        _ ->
          # limit reached: postpone, try again next tick
          m
      end
    end
  end

  defp make_order(m, level, urgent?, counter, interval) do
    id = m.next_id
    {seed, m} = rand_seed(m)
    order = Orders.build(id, level, urgent?, m.now, counter, seed, m.base_times[level])

    {m, content_ids} =
      Enum.reduce(order.contents, {m, []}, fn c, {acc, ids} ->
        {iid, acc} = new_id(acc)

        item = %{
          id: iid,
          kind: :content,
          order_id: id,
          ctype: c.ctype,
          size: c.size,
          weight: c.weight,
          damaged: false,
          defective: false,
          last_holder: nil
        }

        acc = put_in(acc.items[iid], item)
        {acc, [iid | ids]}
      end)

    st = m.stations[counter]
    m = put_in(m.stations[counter], %{st | slot: Enum.reverse(content_ids)})
    order = Map.put(order, :content_ids, Enum.reverse(content_ids))

    m = %{
      m
      | next_id: m.next_id + 1,
        orders: Map.put(m.orders, id, order),
        next_order_at: m.now + interval
    }

    emit(m, %{kind: :order_new, order_id: id})
  end

  defp free_counters(m) do
    busy = for {_, o} <- m.orders, not o.closed, do: o.counter

    for {pos, %{kind: :counter, slot: []}} <- m.stations, pos not in busy, do: pos
  end

  defp expire_orders(m) do
    for {_, o} <- m.orders, not o.closed, m.now >= o.deadline, reduce: m do
      acc -> close_expired(acc, o)
    end
  end

  defp close_expired(m, o) do
    parcel_ids = items_of_order(m, o.id)
    # penalty goes to whoever held the parcel last (nobody touched it: no penalty)
    holder =
      parcel_ids |> Enum.map(&m.items[&1].last_holder) |> Enum.reject(&is_nil/1) |> List.last()

    m =
      Enum.reduce(parcel_ids, m, fn iid, acc ->
        update_in(acc.items[iid], &Map.put(&1, :defective, true))
      end)

    m = put_in(m.orders[o.id], %{o | closed: true})
    m = emit(m, %{kind: :order_expired, order_id: o.id})

    case holder && m.players[holder] do
      nil -> m
      false -> m
      _ -> add_score(m, holder, -Orders.expiry_penalty(o.level), :expired)
    end
  end

  # every live item that belongs to the order: contents, and the boxes containing them
  defp items_of_order(m, order_id) do
    contents = for {id, %{kind: :content, order_id: ^order_id}} <- m.items, do: id

    boxes =
      for {id, %{kind: :box, contents: cs}} <- m.items, Enum.any?(cs, &(&1 in contents)), do: id

    contents ++ boxes
  end

  ## Stock -------------------------------------------------------------------

  defp regen_stock(m) do
    stations =
      Map.new(m.stations, fn
        {pos, %{kind: :boxes, stock: stock} = s} ->
          regen = s.regen + @tick_ms

          if regen >= @stock_regen_ms do
            # refill the emptiest kind first
            {kind, n} = Enum.min_by(stock, fn {_, n} -> n end)
            stock = if n < @stock_cap, do: Map.put(stock, kind, n + 1), else: stock
            {pos, %{s | stock: stock, regen: 0}}
          else
            {pos, %{s | regen: regen}}
          end

        other ->
          other
      end)

    %{m | stations: stations}
  end

  ## Input: E key ---------------------------------------------------------------

  def set_choice(m, pid, choice) when choice in ~w(envelope s m l film)a,
    do: update_player(m, pid, &%{&1 | choice: choice})

  def set_choice(m, _pid, _), do: m

  def set_index(m, pid, i) when is_integer(i) and i in 100_000..999_999,
    do: update_player(m, pid, &%{&1 | index: i, index_ok: true})

  def set_index(m, _, _), do: m

  @doc """
  Pick from the window opened at `B`: sets the choice and takes the item at once. Only valid
  while the player still faces the storage with empty hands.
  """
  def pick_item(m, pid, choice) when choice in ~w(envelope s m l film)a do
    with %{left: false, hand: nil} = p <- m.players[pid],
         {:station, pos} <- target(m, p),
         %{kind: :boxes} <- m.stations[pos] do
      m = update_player(m, pid, &%{&1 | choice: choice})
      take_from_boxes(m, m.players[pid], pos)
    else
      _ -> m
    end
  end

  def pick_item(m, _pid, _), do: m

  @doc "`E` pressed. Tap vs. hold is decided on release or by the tick (work/inspect)."
  def e_down(m, pid) do
    with %{left: false, inspecting: nil} = p <- m.players[pid] do
      put_in(m.players[pid], %{p | e_down_at: m.now, holding: true})
    else
      _ -> m
    end
  end

  def e_up(m, pid) do
    case m.players[pid] do
      %{left: false} = p ->
        held_for = if p.e_down_at, do: m.now - p.e_down_at, else: 0
        m = abort_work_if_volatile(m, pid)
        m = update_player(m, pid, &%{&1 | holding: false, e_down_at: nil})

        cond do
          p.inspecting != nil -> m
          p.e_down_at == nil -> m
          held_for < @hold_work_ms -> interact(m, pid)
          true -> m
        end

      _ ->
        m
    end
  end

  def close_inspect(m, pid) do
    update_player(m, pid, &%{&1 | inspecting: nil, holding: false, e_down_at: nil})
  end

  # holding E for 0.7 s with a parcel in hand opens the inspection window
  defp check_inspect(m) do
    for {pid, p} <- m.players,
        not p.left,
        p.holding,
        p.hand != nil,
        inspectable?(m, p.hand),
        p.inspecting == nil,
        p.e_down_at != nil,
        m.now - p.e_down_at >= @inspect_ms,
        reduce: m do
      acc ->
        acc =
          update_player(acc, pid, &%{&1 | inspecting: &1.hand, holding: false, e_down_at: nil})

        emit(acc, %{kind: :inspect_open, player: pid, item: p.hand})
    end
  end

  ## Mouse commands from the station windows ----------------------------------------------

  @reach 1.5
  # the counter stands behind one wall cell, so it is reached from farther away
  @counter_reach 2.5

  @doc """
  A button in a station window. Actions: `:take` (args: item), `:put`, `:work` (args: index, for
  the labelling table), `:stop`. The player must be within reach of the station.
  """
  def station_action(m, pid, pos, action, args \\ %{}) do
    with %{left: false, inspecting: nil} = p <- m.players[pid],
         %{kind: kind} = st <- m.stations[pos] do
      if in_reach?(p, pos, kind),
        do: do_station_action(m, p, pos, st, action, args),
        else: blocked(m, p, :too_far)
    else
      _ -> m
    end
  end

  @doc "Whether the player stands close enough to use the station."
  def in_reach?(p, {sx, sy}, kind) do
    r = if kind == :counter, do: @counter_reach, else: @reach
    :math.sqrt(:math.pow(p.x - (sx + 0.5), 2) + :math.pow(p.y - (sy + 0.5), 2)) <= r
  end

  defp do_station_action(m, p, pos, st, :take, args) do
    cond do
      p.hand != nil ->
        blocked(m, p, :hands_full)

      st.kind == :boxes ->
        case args[:item] do
          item when item in ~w(envelope s m l film)a ->
            m = update_player(m, p.id, &%{&1 | choice: item})
            take_from_boxes(m, m.players[p.id], pos)

          _ ->
            m
        end

      st.kind in [:counter | @work_kinds] ->
        case args[:item] do
          iid when is_integer(iid) ->
            if iid in st.slot, do: take_slot_item(m, p, pos, iid), else: m

          _ ->
            take_first(m, p, pos)
        end

      true ->
        m
    end
  end

  defp do_station_action(m, p, pos, st, :put, _args) do
    case {st.kind, p.hand} do
      {_, nil} -> blocked(m, p, :nothing_to_do)
      {:trash, iid} -> trash(m, p, iid)
      {:outlet, iid} -> deliver(m, p, iid)
      {kind, iid} when kind in @work_kinds -> put_on_station(m, p, pos, iid)
      _ -> blocked(m, p, :cannot_place_here)
    end
  end

  defp do_station_action(m, p, pos, st, :work, args) do
    m =
      case args[:index] do
        i when st.kind == :label and is_integer(i) -> set_index(m, p.id, i)
        _ -> m
      end

    p = m.players[p.id]

    cond do
      p.hand != nil ->
        blocked(m, p, :hands_full)

      st.kind not in @work_kinds ->
        m

      true ->
        case st.slot do
          [iid] ->
            with :ok <- work_allowed(m, st.kind, m.items[iid]),
                 :ok <- index_chosen(m, p, st.kind) do
              update_player(m, p.id, &%{&1 | work_at: pos})
            else
              {:error, :choose_index} -> blocked(m, p, :choose_index)
              {:error, reason} -> blocked(m, p, reason)
            end

          _ ->
            blocked(m, p, :nothing_to_do)
        end
    end
  end

  defp do_station_action(m, p, _pos, _st, :stop, _args), do: stop_work(m, p.id)
  defp do_station_action(m, _p, _pos, _st, _action, _args), do: m

  defp take_slot_item(m, p, pos, iid) do
    m = abort_work_at(m, pos)
    m = put_in(m.stations[pos], %{m.stations[pos] | slot: List.delete(m.stations[pos].slot, iid)})
    take_to_hand(m, p, iid)
  end

  @doc "A click on an item lying on the floor: pick it up if the player is close and has empty hands."
  def pickup_floor(m, pid, {x, y} = pos) do
    with %{left: false, hand: nil, inspecting: nil} = p <- m.players[pid],
         false <- Map.has_key?(m.stations, pos),
         iid when iid != nil <- floor_item_at(m, pos),
         true <-
           :math.sqrt(:math.pow(p.x - (x + 0.5), 2) + :math.pow(p.y - (y + 0.5), 2)) <= @reach do
      m |> stop_work(pid) |> take_to_hand(m.players[pid], iid)
    else
      _ -> m
    end
  end

  @doc "Button \"inspect\": the same window as holding E for 0.7 s."
  def inspect_hand(m, pid) do
    case m.players[pid] do
      %{left: false, hand: h, inspecting: nil} when h != nil ->
        if inspectable?(m, h), do: start_inspect(m, pid, h), else: m

      _ ->
        m
    end
  end

  # film has nothing to compare with the order: it can be carried but not inspected
  defp inspectable?(m, iid), do: match?(%{kind: k} when k in [:box, :content], m.items[iid])

  defp start_inspect(m, pid, h) do
    m = update_player(m, pid, &%{&1 | inspecting: h, holding: false, e_down_at: nil})
    m = stop_work(m, pid)
    emit(m, %{kind: :inspect_open, player: pid, item: h})
  end

  @doc "Button \"put on the floor\": the item is set down gently (no damage)."
  def put_down(m, pid) do
    case m.players[pid] do
      %{left: false, hand: h, inspecting: nil} = p when h != nil ->
        m |> drop_hand_item(p) |> stop_work(pid)

      _ ->
        m
    end
  end

  ## Interact (tap) -------------------------------------------------------------

  defp interact(m, pid) do
    p = m.players[pid]

    case target(m, p) do
      {:station, pos} -> interact_station(m, p, pos)
      {:player, other} -> give(m, p, other)
      {:floor, pos} -> floor_action(m, p, pos)
    end
  end

  # What is the player facing? Stations win over the floor.
  defp target(m, p) do
    {cx, cy} = cell_of(p)
    {fx, fy} = norm({p.fx, p.fy})

    dirs =
      for {dx, dy} <- [{1, 0}, {-1, 0}, {0, 1}, {0, -1}] do
        {dx * fx + dy * fy, {dx, dy}}
      end
      |> Enum.sort_by(&elem(&1, 0), :desc)

    station =
      Enum.find_value(dirs, fn {dot, {dx, dy}} ->
        if dot >= 0.3, do: station_at(m, {cx + dx, cy + dy}, {cx + dx * 2, cy + dy * 2})
      end)

    cond do
      station != nil -> {:station, station}
      other = player_in_front(m, p) -> {:player, other}
      true -> floor_target(m, dirs, {cx, cy})
    end
  end

  defp station_at(m, near, far) do
    cond do
      match?(%{kind: k} when k != :counter, m.stations[near]) -> near
      # counter is reached through exactly one wall cell
      match?(%{kind: :counter}, m.stations[far]) and not Map.has_key?(m.stations, near) -> far
      true -> nil
    end
  end

  defp floor_target(m, dirs, {cx, cy}) do
    {_, {dx, dy}} = hd(dirs)
    pos = {cx + dx, cy + dy}
    if walkable?(m, pos), do: {:floor, pos}, else: {:floor, {cx, cy}}
  end

  # Items only lie on interior floor. Without map info (unit tests) any non-station cell counts.
  defp walkable?(%{floor: nil} = m, pos), do: not Map.has_key?(m.stations, pos)
  defp walkable?(m, pos), do: MapSet.member?(m.floor, pos)

  defp player_in_front(m, p) do
    {fx, fy} = norm({p.fx, p.fy})

    m.players
    |> Map.values()
    |> Enum.filter(&(not &1.left and &1.id != p.id))
    |> Enum.map(fn o ->
      {dx, dy} = {o.x - p.x, o.y - p.y}
      d = :math.sqrt(dx * dx + dy * dy)
      dot = if d > 0, do: (dx * fx + dy * fy) / d, else: 1.0
      {d, dot, o}
    end)
    |> Enum.filter(fn {d, dot, _} -> d <= @give_range and dot > 0.5 end)
    |> Enum.min_by(&elem(&1, 0), fn -> nil end)
    |> case do
      nil -> nil
      {_, _, o} -> o
    end
  end

  # Floor: pick up an item lying on the target cell, else drop the held one.
  defp floor_action(m, p, pos) do
    floor_item = floor_item_at(m, pos)

    cond do
      p.hand == nil and floor_item != nil -> take_to_hand(m, p, floor_item)
      p.hand != nil and floor_item == nil -> drop_to_floor(m, p, pos)
      true -> emit(m, %{kind: :blocked, player: p.id, reason: :nothing_to_do})
    end
  end

  defp give(m, p, other) do
    cond do
      p.hand == nil ->
        m

      other.hand != nil or other.inspecting != nil ->
        emit(m, %{kind: :blocked, player: p.id, reason: :hands_full})

      true ->
        iid = p.hand
        m = update_player(m, p.id, &%{&1 | hand: nil})
        m = update_player(m, other.id, &%{&1 | hand: iid})
        m = set_loc(m, iid, {:hand, other.id})
        m |> touch(iid, other.id) |> emit(%{kind: :given, from: p.id, to: other.id, item: iid})
    end
  end

  ## Stations ---------------------------------------------------------------------

  defp interact_station(m, p, pos) do
    st = m.stations[pos]

    case {st.kind, p.hand} do
      {:boxes, nil} ->
        emit(m, %{kind: :choose_open, player: p.id, what: :container, pos: Tuple.to_list(pos)})

      {:boxes, _} ->
        blocked(m, p, :cannot_place_here)

      {:counter, nil} ->
        take_first(m, p, pos)

      {:counter, _} ->
        blocked(m, p, :cannot_place_here)

      {:trash, nil} ->
        m

      {:trash, iid} ->
        trash(m, p, iid)

      {:outlet, nil} ->
        m

      {:outlet, iid} ->
        deliver(m, p, iid)

      {kind, nil} when kind in @work_kinds ->
        take_first(m, p, pos)

      {kind, iid} when kind in @work_kinds ->
        put_on_station(m, p, pos, iid)
    end
  end

  defp blocked(m, p, reason), do: emit(m, %{kind: :blocked, player: p.id, reason: reason})

  defp take_from_boxes(m, p, pos) do
    st = m.stations[pos]
    choice = p.choice

    case st.stock[choice] do
      n when is_integer(n) and n > 0 ->
        {iid, m} = new_id(m)

        item =
          if choice == :film,
            do: %{id: iid, kind: :film, last_holder: p.id},
            else: %{
              id: iid,
              kind: :box,
              size: choice,
              contents: [],
              film: false,
              sealed: false,
              sticker: nil,
              weighed: false,
              scanned: false,
              damaged: false,
              defective: false,
              last_holder: p.id
            }

        m = put_in(m.items[iid], item)
        m = put_in(m.stations[pos], %{st | stock: Map.put(st.stock, choice, n - 1)})
        m = update_player(m, p.id, &%{&1 | hand: iid})
        set_loc(m, iid, {:hand, p.id})

      _ ->
        blocked(m, p, :out_of_stock)
    end
  end

  defp take_first(m, p, pos) do
    st = m.stations[pos]

    case st.slot do
      [] ->
        m

      [iid | rest] ->
        m = abort_work_at(m, pos)
        m = put_in(m.stations[pos], %{m.stations[pos] | slot: rest})
        take_to_hand(m, p, iid)
    end
  end

  defp take_to_hand(m, p, iid) do
    m = update_player(m, p.id, &%{&1 | hand: iid})
    m = set_loc(m, iid, {:hand, p.id})
    touch(m, iid, p.id)
  end

  defp put_on_station(m, p, pos, iid) do
    st = m.stations[pos]
    held = m.items[iid]

    case st.slot do
      [] ->
        m = update_player(m, p.id, &%{&1 | hand: nil})
        m = put_in(m.stations[pos], %{st | slot: [iid], progress: 0, worker: nil})
        m = set_loc(m, iid, {:cell, pos})

        # a sealed parcel on the labelling table: the sticker index is chosen in a window
        if st.kind == :label and held.kind == :box and held.sealed do
          m = update_player(m, p.id, &%{&1 | index_ok: false})
          emit(m, %{kind: :choose_open, player: p.id, what: :index, pos: Tuple.to_list(pos)})
        else
          m
        end

      [box_id] ->
        box = m.items[box_id]

        cond do
          # contents or film go into a box that is open on the station
          box.kind == :box and not box.sealed and held.kind in [:content, :film] and
              st.kind == :packing ->
            insert_into_box(m, p, pos, box, held)

          true ->
            blocked(m, p, :station_occupied)
        end

      _ ->
        blocked(m, p, :station_occupied)
    end
  end

  defp insert_into_box(m, p, pos, box, held) do
    cond do
      held.kind == :film and box.film ->
        blocked(m, p, :already_has_film)

      held.kind == :content and length(box.contents) >= 2 ->
        blocked(m, p, :box_full)

      true ->
        m = update_player(m, p.id, &%{&1 | hand: nil})
        m = abort_work_at(m, pos)

        box =
          case held.kind do
            :film -> %{box | film: true}
            :content -> %{box | contents: box.contents ++ [held.id]}
          end

        m = put_in(m.items[box.id], box)

        m =
          if held.kind == :film,
            do: %{m | items: Map.delete(m.items, held.id)},
            else: set_loc(m, held.id, {:inside, box.id})

        touch(m, box.id, p.id)
    end
  end

  ## Floor items --------------------------------------------------------------------

  defp floor_item_at(m, pos) do
    Enum.find_value(m.items, fn {id, it} -> if it[:loc] == {:cell, pos}, do: id end)
  end

  defp drop_to_floor(m, p, pos) do
    iid = p.hand
    m = update_player(m, p.id, &%{&1 | hand: nil})
    m = set_loc(m, iid, {:cell, pos})
    # fragile things break when dropped on the floor
    m = damage_item(m, iid, p.id, :floor)
    touch(m, iid, p.id)
  end

  defp drop_hand_item(m, %{hand: nil}), do: m

  defp drop_hand_item(m, p) do
    pos = cell_of(p)
    iid = p.hand
    m = update_player(m, p.id, &%{&1 | hand: nil})
    set_loc(m, iid, {:cell, free_floor_cell(m, pos)})
  end

  defp fall(m, p, _why) do
    iid = p.hand
    m = update_player(m, p.id, &%{&1 | hand: nil, inspecting: nil})
    m = set_loc(m, iid, {:cell, free_floor_cell(m, cell_of(p))})
    m = damage_item(m, iid, p.id, :fall)
    m = abort_work(m, p.id)
    emit(m, %{kind: :dropped, player: p.id, item: iid})
  end

  # If the cell already has an item, scatter to a neighbour cell without a station.
  defp free_floor_cell(m, {x, y} = pos) do
    candidates = [
      pos,
      {x + 1, y},
      {x - 1, y},
      {x, y + 1},
      {x, y - 1},
      {x + 1, y + 1},
      {x - 1, y - 1}
    ]

    Enum.find(
      candidates,
      pos,
      &(floor_item_at(m, &1) == nil and not Map.has_key?(m.stations, &1))
    )
  end

  ## Damage -----------------------------------------------------------------------

  # Hidden damage must not be a mystery: whoever was holding the item is told at once.
  defp damage_item(m, iid, pid, why) do
    after_m = damage_item(m, iid)

    if after_m.items[iid] != m.items[iid],
      do: emit(after_m, %{kind: :damaged, player: pid, why: why}),
      else: after_m
  end

  defp damage_item(m, iid) do
    case m.items[iid] do
      %{kind: :content, ctype: :fragile} = it ->
        put_in(m.items[iid], %{it | damaged: true})

      %{kind: :box, contents: cs, film: film} = box ->
        fragile? = Enum.any?(cs, &(m.items[&1][:ctype] == :fragile))
        # film protects against one hit-free fall; unprotected fragile contents break
        if fragile? and not film, do: put_in(m.items[iid], %{box | damaged: true}), else: m

      _ ->
        m
    end
  end

  ## Work (hold E at P / W / L / S) ------------------------------------------------

  defp progress_work(m) do
    for {_pid, p} <- m.players, not p.left, reduce: m do
      acc ->
        cond do
          # started with a button in a station window
          p.work_at != nil ->
            work_by_button(acc, acc.players[p.id])

          # started by holding E
          p.holding and p.hand == nil and p.inspecting == nil and p.e_down_at != nil and
              acc.now - p.e_down_at >= @hold_work_ms ->
            do_work(acc, p)

          true ->
            acc
        end
    end
  end

  # Button work goes on while the player stays in reach with empty hands; walking away stops it
  # (W and L lose their progress, P and S keep it, as with E).
  defp work_by_button(m, p) do
    pos = p.work_at
    st = m.stations[pos]

    if p.hand != nil or p.inspecting != nil or not in_reach?(p, pos, st.kind) do
      m |> stop_work(p.id)
    else
      case advance_work(m, p, pos) do
        {:ok, m} -> m
        {:error, reason} -> m |> stop_work(p.id) |> blocked(p, reason)
        :skip -> stop_work(m, p.id)
      end
    end
  end

  defp stop_work(m, pid) do
    m = update_player(m, pid, &%{&1 | work_at: nil})
    abort_work_if_volatile(m, pid)
  end

  defp do_work(m, p) do
    case target(m, p) do
      {:station, pos} ->
        case advance_work(m, p, pos) do
          {:ok, m} -> m
          {:error, reason} -> emit_once(m, p.id, reason, pos)
          :skip -> m
        end

      _ ->
        m
    end
  end

  # One tick of work at `pos`.
  defp advance_work(m, p, pos) do
    st = m.stations[pos]

    with true <- st.kind in @work_kinds,
         [iid] <- st.slot,
         :ok <- work_allowed(m, st.kind, m.items[iid]),
         :ok <- index_chosen(m, p, st.kind) do
      need = work_ms(m, st.kind, m.items[iid])
      # a different worker starting resets progress
      st = if st.worker != nil and st.worker != p.id, do: %{st | progress: 0}, else: st
      progress = st.progress + @tick_ms
      st = %{st | progress: progress, worker: p.id}
      m = put_in(m.stations[pos], st)
      {:ok, if(progress >= need, do: complete_work(m, pos, p), else: m)}
    else
      {:error, reason} -> {:error, reason}
      _ -> :skip
    end
  end

  defp index_chosen(_m, _p, kind) when kind != :label, do: :ok
  defp index_chosen(_m, %{index_ok: true}, :label), do: :ok
  defp index_chosen(_m, _p, :label), do: {:error, :choose_index}

  defp emit_once(m, pid, :choose_index, pos) do
    p = m.players[pid]

    if p.e_down_at != nil and m.now - p.e_down_at < @hold_work_ms + @tick_ms,
      do: emit(m, %{kind: :choose_open, player: pid, what: :index, pos: Tuple.to_list(pos)}),
      else: m
  end

  defp emit_once(m, pid, reason, _pos) do
    # avoid spamming one blocked event every tick: only on the first tick of the hold
    p = m.players[pid]

    if p.e_down_at != nil and m.now - p.e_down_at < @hold_work_ms + @tick_ms,
      do: emit(m, %{kind: :blocked, player: pid, reason: reason}),
      else: m
  end

  defp work_allowed(m, kind, item) do
    cond do
      item.kind != :box -> {:error, :not_a_parcel}
      kind == :packing -> packing_allowed(m, item)
      not item.sealed -> {:error, :not_sealed}
      true -> :ok
    end
  end

  defp packing_allowed(m, box) do
    cond do
      box.sealed -> {:error, :already_sealed}
      box.contents == [] -> {:error, :box_empty}
      box_mismatch?(m, box) -> {:error, :size_mismatch}
      needs_film?(m, box) and not box.film -> {:error, :needs_film}
      true -> :ok
    end
  end

  defp needs_film?(m, box), do: Enum.any?(box.contents, &(m.items[&1][:ctype] == :fragile))

  defp box_mismatch?(m, box) do
    spec = Enum.map(box.contents, &%{size: m.items[&1].size})
    Orders.box_size(spec) != box.size
  end

  defp work_ms(_m, :packing, box),
    do:
      Orders.op_ms().packing +
        if(Map.get(box, :film, false), do: Orders.op_ms().film_extra, else: 0)

  defp work_ms(_m, :scale, _), do: Orders.op_ms().scale
  defp work_ms(_m, :label, _), do: Orders.op_ms().label
  defp work_ms(_m, :scanner, _), do: Orders.op_ms().scanner

  defp complete_work(m, pos, p) do
    st = m.stations[pos]
    [iid] = st.slot
    box = m.items[iid]

    {m, ev} =
      case st.kind do
        :packing ->
          {put_in(m.items[iid], %{box | sealed: true}),
           %{kind: :work_done, station: :packing, player: p.id}}

        :scale ->
          weight = box.contents |> Enum.map(&m.items[&1].weight) |> total_weight()

          {put_in(m.items[iid], %{box | weighed: true}),
           %{kind: :weighed, player: p.id, weight: weight, station: :scale}}

        :label ->
          m = update_player(m, p.id, &%{&1 | index_ok: false})

          {put_in(m.items[iid], %{box | sticker: p.index}),
           %{kind: :work_done, station: :label, player: p.id}}

        :scanner ->
          {put_in(m.items[iid], %{box | scanned: true}),
           %{kind: :work_done, station: :scanner, player: p.id}}
      end

    m = put_in(m.stations[pos], %{m.stations[pos] | progress: 0, worker: nil})
    m = update_player(m, p.id, &%{&1 | work_at: nil})
    m = touch(m, iid, p.id)
    emit(m, Map.put(ev, :pos, Tuple.to_list(pos)))
  end

  # W and L abort when the player lets go or walks away; P and S just pause.
  defp abort_work_if_volatile(m, pid) do
    for {pos, %{worker: ^pid, kind: k}} <- m.stations, k in [:scale, :label], reduce: m do
      acc -> put_in(acc.stations[pos], %{acc.stations[pos] | progress: 0, worker: nil})
    end
  end

  defp abort_work(m, pid) do
    for {pos, %{worker: ^pid}} <- m.stations, reduce: m do
      acc -> put_in(acc.stations[pos], %{acc.stations[pos] | progress: 0, worker: nil})
    end
  end

  defp abort_work_at(m, pos),
    do: put_in(m.stations[pos], %{m.stations[pos] | progress: 0, worker: nil})

  ## Trash / deliver ----------------------------------------------------------------

  defp trash(m, p, iid) do
    m = update_player(m, p.id, &%{&1 | hand: nil, trashed: &1.trashed + 1})
    m = remove_item_tree(m, iid)
    emit(m, %{kind: :trashed, player: p.id})
  end

  defp remove_item_tree(m, iid) do
    case m.items[iid] do
      %{kind: :box, contents: cs} ->
        items = Map.drop(m.items, [iid | cs])
        %{m | items: items}

      _ ->
        %{m | items: Map.delete(m.items, iid)}
    end
  end

  defp deliver(m, p, iid) do
    item = m.items[iid]

    cond do
      item.kind != :box or not item.sealed ->
        blocked(m, p, :not_a_parcel)

      true ->
        m = update_player(m, p.id, &%{&1 | hand: nil})
        order_id = parcel_order(m, item)
        order = m.orders[order_id]
        # judge the parcel while its contents still exist, then take it out of the world
        verdict = if order == nil or order.closed, do: :closed, else: check_parcel(m, item, order)
        m = remove_item_tree(m, iid)

        case verdict do
          :closed -> emit(m, %{kind: :rejected, player: p.id, reason: :order_closed})
          :ok -> score_delivery(m, p, order)
          {:error, why} -> score_error(m, p, order, why)
        end
    end
  end

  defp parcel_order(m, box) do
    box.contents |> Enum.map(&m.items[&1][:order_id]) |> Enum.reject(&is_nil/1) |> List.first()
  end

  @doc false
  def check_parcel(m, box, order) do
    contents = Enum.map(box.contents, &m.items[&1])
    weight = contents |> Enum.map(& &1.weight) |> Enum.sum()

    cond do
      box.defective or Enum.any?(contents, &(&1.defective or &1.damaged)) or box.damaged ->
        {:error, :damaged}

      Enum.sort_by(Enum.map(contents, &{&1.order_id, &1.size, &1.ctype}), & &1) !=
          Enum.sort_by(Enum.map(order.contents, &{order.id, &1.size, &1.ctype}), & &1) ->
        {:error, :wrong_contents}

      box.size != order.box ->
        {:error, :wrong_box}

      order.film and not box.film ->
        {:error, :missing_film}

      Orders.needs_weighing?(order.level) and not box.weighed ->
        {:error, :not_weighed}

      order.weight_limit != nil and weight > order.weight_limit ->
        {:error, :overweight}

      not box.scanned ->
        {:error, :not_scanned}

      box.sticker != order.index ->
        {:error, :wrong_index}

      true ->
        :ok
    end
  end

  defp score_delivery(m, p, order) do
    remaining = (order.deadline - m.now) / order.total_ms
    pts = Orders.points(order.level, order.urgent, remaining, p.streak)
    m = put_in(m.orders[order.id], %{order | closed: true})
    m = add_score(m, p.id, pts, :delivered)
    m = update_player(m, p.id, &%{&1 | streak: &1.streak + 1, clean: &1.clean + 1})
    emit(m, %{kind: :delivered, player: p.id, order_id: order.id, points: pts})
  end

  defp score_error(m, p, order, why) do
    m = put_in(m.orders[order.id], %{order | closed: true})
    m = add_score(m, p.id, -Orders.error_penalty(order.level), :error)
    m = update_player(m, p.id, &%{&1 | streak: 0, errors: &1.errors + 1})
    emit(m, %{kind: :delivery_error, player: p.id, order_id: order.id, reason: why})
  end

  defp add_score(m, pid, delta, _why) do
    update_player(m, pid, &%{&1 | score: max(0, &1.score + delta)})
  end

  ## Inspection ----------------------------------------------------------------------

  # an empty box sums to integer 0, which Float.round/2 rejects: start from 0.0
  defp total_weight(weights), do: weights |> Enum.reduce(0.0, &(&1 + &2)) |> Float.round(1)

  @doc "Full parcel details (including hidden parameters) for the player holding it."
  def inspect_payload(m, pid) do
    with %{inspecting: iid} when not is_nil(iid) <- m.players[pid],
         %{kind: :box} = box <- m.items[iid] do
      contents = Enum.map(box.contents, &m.items[&1])
      order_id = parcel_order(m, box)
      order = m.orders[order_id]

      %{
        item: iid,
        actual: %{
          box: box.size,
          contents: Enum.map(contents, &%{type: &1.ctype, size: &1.size}),
          weight: contents |> Enum.map(& &1.weight) |> total_weight(),
          sticker: box.sticker,
          film: box.film,
          sealed: box.sealed,
          weighed: box.weighed,
          scanned: box.scanned,
          damaged: box.damaged or Enum.any?(contents, &(&1.damaged or &1.defective))
        },
        required:
          order &&
            %{
              box: order.box,
              contents: Enum.map(order.contents, &%{type: &1.ctype, size: &1.size}),
              weight_limit: order.weight_limit,
              index: order.index,
              film: order.film,
              weigh: Orders.needs_weighing?(order.level)
            }
      }
    else
      %{kind: :content} = c ->
        %{item: c.id, actual: %{type: c.ctype, size: c.size, damaged: c.damaged}, required: nil}

      _ ->
        nil
    end
  end

  ## Result ----------------------------------------------------------------------------

  @doc "Final ranking: score, then more clean deliveries, then fewer trashed items; ties keep join order."
  def ranking(m) do
    m.players
    |> Map.values()
    |> Enum.sort_by(fn p -> {-p.score, -p.clean, p.trashed} end)
    |> Enum.with_index(1)
    |> Enum.map(fn {p, place} ->
      %{place: place, player: p.id, nick: p.nick, score: p.score, clean: p.clean, left: p.left}
    end)
  end

  ## Snapshot for clients -----------------------------------------------------------------

  def snapshot(m) do
    %{
      t: m.now,
      duration: m.duration_ms,
      phase: elem(Orders.phase(min(m.now / m.duration_ms, 1.0)), 0),
      players:
        for(
          p <- Map.values(m.players),
          not p.left,
          do: %{
            id: p.id,
            nick: p.nick,
            appearance: p.appearance,
            x: p.x,
            y: p.y,
            vx: p.vx,
            vy: p.vy,
            fx: p.fx,
            fy: p.fy,
            hand: p.hand && public_item(m, p.hand),
            score: p.score,
            streak: p.streak,
            dash_cd: p.dash_cd,
            stun: p.stun,
            inspecting: p.inspecting != nil
          }
        ),
      scores:
        for(
          p <- Map.values(m.players),
          do: %{id: p.id, nick: p.nick, score: p.score, left: p.left}
        ),
      # floor items only: an item on a station is already listed in that station's `slot`
      # (its location is the station cell), so listing it here too drew it twice
      items:
        for(
          {_, %{loc: {:cell, pos}} = it} <- m.items,
          not Map.has_key?(m.stations, pos),
          do: %{pos: Tuple.to_list(pos), item: public_item(m, it.id)}
        ),
      stations:
        for(
          {pos, %{kind: k} = s} <- m.stations,
          k in (@work_kinds ++ [:counter, :boxes]),
          do: %{
            pos: Tuple.to_list(pos),
            kind: k,
            slot: Enum.map(s.slot, &public_item(m, &1)),
            progress: s.progress,
            need: station_need(m, s),
            worker: s.worker,
            stock: s.stock
          }
        ),
      orders:
        for(
          {_, o} <- m.orders,
          not o.closed,
          do: %{
            id: o.id,
            level: o.level,
            urgent: o.urgent,
            contents: Enum.map(o.contents, &Map.take(&1, [:size, :ctype])),
            box: o.box,
            film: o.film,
            weight_limit: o.weight_limit,
            index: o.index,
            remaining_ms: max(o.deadline - m.now, 0),
            total_ms: o.total_ms,
            counter: Tuple.to_list(o.counter)
          }
        )
    }
  end

  defp station_need(m, %{kind: kind, slot: [iid]}) when kind in @work_kinds do
    case m.items[iid] do
      %{kind: :box} = box -> work_ms(m, kind, box)
      _ -> nil
    end
  end

  defp station_need(_m, _s), do: nil

  # Only what the sprite shows: no weight, sticker index or hidden damage.
  defp public_item(m, iid) do
    case m.items[iid] do
      %{kind: :content} = c ->
        %{id: c.id, kind: :content, size: c.size, type: c.ctype}

      %{kind: :box} = b ->
        %{
          id: b.id,
          kind: :box,
          size: b.size,
          sealed: b.sealed,
          film: b.film,
          filled: length(b.contents)
        }

      %{kind: :film} = f ->
        %{id: f.id, kind: :film}

      nil ->
        nil
    end
  end

  ## Helpers ----------------------------------------------------------------------------------

  defp update_player(m, pid, fun) do
    case m.players[pid] do
      nil -> m
      p -> put_in(m.players[pid], fun.(p))
    end
  end

  defp set_loc(m, iid, loc), do: update_in(m.items[iid], &Map.put(&1, :loc, loc))
  defp touch(m, iid, pid), do: update_in(m.items[iid], &Map.put(&1, :last_holder, pid))
  defp new_id(m), do: {m.next_id, %{m | next_id: m.next_id + 1}}

  defp cell_of(p), do: {floor(p.x), floor(p.y)}

  defp norm({x, y}) do
    l = :math.sqrt(x * x + y * y)
    if l < 1.0e-6, do: {0.0, 1.0}, else: {x / l, y / l}
  end

  defp rand_uniform(m) do
    {v, rng} = :rand.uniform_s(m.rng)
    {v, %{m | rng: rng}}
  end

  defp pick(m, list) do
    {i, rng} = :rand.uniform_s(length(list), m.rng)
    {Enum.at(list, i - 1), %{m | rng: rng}}
  end

  defp rand_seed(m) do
    {i, rng} = :rand.uniform_s(1_000_000_000, m.rng)
    {i, %{m | rng: rng}}
  end
end
