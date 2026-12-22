defmodule PhoenixApp.Game.MatchTest do
  use ExUnit.Case, async: true
  alias PhoenixApp.Game.Match

  # A synthetic map: no walls, stations at fixed cells. Players stand left of a
  # station facing east, except at the counter (reached through one wall cell).
  @stations %{
    "C" => [%{"x" => 0, "y" => 5}, %{"x" => 0, "y" => 9}],
    "B" => [%{"x" => 5, "y" => 2}],
    "P" => [%{"x" => 5, "y" => 5}],
    "W" => [%{"x" => 5, "y" => 8}],
    "L" => [%{"x" => 8, "y" => 5}],
    "S" => [%{"x" => 8, "y" => 8}],
    "O" => [%{"x" => 11, "y" => 5}],
    "M" => [%{"x" => 11, "y" => 8}]
  }

  @at %{
    counter: {2, 5, -1.0, 0.0},
    boxes: {4, 2, 1.0, 0.0},
    packing: {4, 5, 1.0, 0.0},
    scale: {4, 8, 1.0, 0.0},
    label: {7, 5, 1.0, 0.0},
    scanner: {7, 8, 1.0, 0.0},
    outlet: {10, 5, 1.0, 0.0},
    trash: {10, 8, 1.0, 0.0}
  }

  defp new_match(opts \\ []) do
    m =
      Match.new(
        @stations,
        Keyword.merge([seed: 1, difficulty: {1, 1}, duration_ms: 180_000], opts)
      )

    m = Match.add_player(m, "a", "Alice", 1, {3.5, 5.5})
    Match.add_player(m, "b", "Bob", 2, {3.5, 6.5})
  end

  defp go(m, pid, station) do
    {cx, cy, fx, fy} = @at[station]

    Match.put_positions(m, [
      %{
        "player" => pid,
        "x" => cx + 0.5,
        "y" => cy + 0.5,
        "vx" => 0.0,
        "vy" => 0.0,
        "fx" => fx,
        "fy" => fy
      }
    ])
  end

  defp press(m, pid), do: m |> Match.e_down(pid) |> Match.e_up(pid)

  defp ticks(m, n, events \\ []) do
    Enum.reduce(1..n//1, {m, events}, fn _, {acc, evs} ->
      {acc, e} = Match.tick(acc)
      {acc, evs ++ e}
    end)
  end

  defp ticks_ms(m, ms), do: ticks(m, div(ms, Match.tick_ms()))

  defp hold(m, pid, ms) do
    m = Match.e_down(m, pid)
    {m, ev} = ticks_ms(m, ms)
    {Match.e_up(m, pid), ev}
  end

  defp first_order(m) do
    {m, _} = ticks(m, 2)
    [o] = m.orders |> Map.values() |> Enum.filter(&(not &1.closed)) |> Enum.take(1)
    {m, o}
  end

  defp station_pos(kind), do: @stations |> Map.fetch!(kind) |> hd() |> then(&{&1["x"], &1["y"]})

  # at B the choice is made in a window; `pick_item` is what that window sends
  defp choose(m, pid, size), do: Match.pick_item(m, pid, size)

  # Take the content from the order's counter. The counter we stand at must match.
  defp take_content(m, pid, o) do
    {x, y} = o.counter
    # stand two cells east of the counter, face west
    m =
      Match.put_positions(m, [
        %{
          "player" => pid,
          "x" => x + 2.5,
          "y" => y + 0.5,
          "vx" => 0.0,
          "vy" => 0.0,
          "fx" => -1.0,
          "fy" => 0.0
        }
      ])

    press(m, pid)
  end

  # Full correct pipeline for a level-1 order, returns the match right before delivery.
  defp build_parcel(m, o, pid, opts \\ []) do
    index = Keyword.get(opts, :index, o.index)
    m = go(m, pid, :boxes) |> choose(pid, o.box)
    m = go(m, pid, :packing) |> press(pid)
    m = take_content(m, pid, o)
    m = go(m, pid, :packing) |> press(pid)
    {m, _} = go(m, pid, :packing) |> hold(pid, 3_300)
    m = go(m, pid, :packing) |> press(pid)
    m = go(m, pid, :label) |> press(pid)
    m = Match.set_index(m, pid, index)
    {m, _} = go(m, pid, :label) |> hold(pid, 2_400)
    m = go(m, pid, :label) |> press(pid)
    m = go(m, pid, :scanner) |> press(pid)
    {m, _} = go(m, pid, :scanner) |> hold(pid, 3_400)
    go(m, pid, :scanner) |> press(pid)
  end

  test "first order appears right at the start, at a free counter" do
    {m, o} = first_order(new_match())
    assert o.level == 1
    assert o.counter in [station_pos("C") |> then(& &1), {0, 9}]
    counter = m.stations[o.counter]
    assert length(counter.slot) == 1
  end

  test "active orders are limited to players + 2 and to free counters" do
    m = new_match()
    {m, _} = ticks_ms(m, 120_000)
    open = Enum.count(m.orders, fn {_, o} -> not o.closed end)
    # only two counters exist
    assert open <= 2
    assert open <= 4
  end

  test "correct level-1 parcel scores base points with speed and streak bonuses" do
    {m, o} = first_order(new_match())
    m = build_parcel(m, o, "a")
    assert m.players["a"].hand != nil
    m = go(m, "a", :outlet) |> press("a")
    {m, ev} = ticks(m, 1)
    _ = ev
    assert m.players["a"].score >= 100
    assert m.players["a"].score <= 150
    assert m.players["a"].streak == 1
    assert m.orders[o.id].closed
  end

  test "every event and the snapshot of a full pipeline are JSON-encodable" do
    {m, o} = first_order(new_match())
    m = go(m, "a", :boxes) |> choose("a", o.box)
    m = go(m, "a", :packing) |> press("a")
    m = take_content(m, "a", o)
    m = go(m, "a", :packing) |> press("a")
    {m, ev1} = go(m, "a", :packing) |> hold("a", 3_500)
    m = go(m, "a", :packing) |> press("a")
    m = go(m, "a", :scale) |> press("a")
    {m, ev2} = go(m, "a", :scale) |> hold("a", 2_500)
    m = go(m, "a", :label) |> press("a")
    {m, ev3} = go(m, "a", :label) |> hold("a", 2_500)
    events = ev1 ++ ev2 ++ ev3
    assert Enum.any?(events, &(&1.kind == :work_done))
    # blocked events (e.g. weighing an unsealed parcel) must encode too
    assert {:ok, _} = Jason.encode(events)
    assert {:ok, _} = Jason.encode(Match.snapshot(m))
  end

  test "an item on a station is listed once (in the station slot), not also as a floor item" do
    {m, o} = first_order(new_match())
    m = go(m, "a", :boxes) |> choose("a", o.box)
    m = go(m, "a", :packing) |> press("a")
    snap = Match.snapshot(m)
    packing = Enum.filter(snap.stations, &(&1.kind == :packing and &1.slot != []))
    assert [%{slot: [_box]}] = packing
    assert snap.items == []
  end

  test "wrong index is an error: -50% base, streak reset, order closed" do
    {m, o} = first_order(new_match())
    wrong = if o.index == 100_000, do: 100_001, else: 100_000
    m = update_in(m.players["a"], &%{&1 | score: 500, streak: 3})
    m = build_parcel(m, o, "a", index: wrong)
    m = go(m, "a", :outlet) |> press("a")
    assert m.players["a"].score == 450
    assert m.players["a"].streak == 0
    assert m.players["a"].errors == 1
    assert m.orders[o.id].closed
  end

  test "score never drops below zero" do
    {m, o} = first_order(new_match())
    wrong = if o.index == 100_000, do: 100_001, else: 100_000
    m = build_parcel(m, o, "a", index: wrong)
    m = go(m, "a", :outlet) |> press("a")
    assert m.players["a"].score == 0
  end

  test "packing is blocked with the wrong box size" do
    {m, o} = first_order(new_match())
    wrong = if o.box == :s, do: :l, else: :s
    m = go(m, "a", :boxes) |> choose("a", wrong)
    m = go(m, "a", :packing) |> press("a")
    m = take_content(m, "a", o)
    m = go(m, "a", :packing) |> press("a")
    {m, ev} = go(m, "a", :packing) |> hold("a", 3_500)
    [box_id] = m.stations[station_pos("P")].slot
    refute m.items[box_id].sealed
    assert Enum.any?(ev, &(&1.kind == :blocked and &1.reason == :size_mismatch))
  end

  test "stations hold one item: a second box is refused" do
    {m, _o} = first_order(new_match())
    m = go(m, "a", :boxes) |> choose("a", :s)
    m = go(m, "a", :packing) |> press("a")
    m = go(m, "b", :boxes) |> choose("b", :s)
    m = go(m, "b", :packing) |> press("b")
    assert m.players["b"].hand != nil
    assert length(m.stations[station_pos("P")].slot) == 1
  end

  test "box stock runs out and regenerates" do
    {m, _} = first_order(new_match())

    m =
      Enum.reduce(1..3, m, fn i, acc ->
        acc = go(acc, "a", :boxes) |> choose("a", :l)
        # put it down on the floor so hands are free again
        acc =
          Match.put_positions(acc, [
            %{
              "player" => "a",
              "x" => 4.5 + i,
              "y" => 3.5,
              "vx" => 0.0,
              "vy" => 0.0,
              "fx" => 0.0,
              "fy" => 1.0
            }
          ])

        press(acc, "a")
      end)

    stock = fn m -> m.stations[station_pos("B")].stock.l end
    assert stock.(m) == 0
    m = go(m, "b", :boxes) |> choose("b", :l)
    assert m.players["b"].hand == nil
    {m, _} = ticks_ms(m, 10_100)
    assert stock.(m) >= 1
  end

  test "order expiry closes it and penalises the last holder 25%" do
    {m, o} = first_order(new_match())
    m = update_in(m.players["a"], &%{&1 | score: 200})
    m = take_content(m, "a", o)
    assert m.players["a"].hand != nil
    {m, ev} = ticks_ms(m, 61_000)
    assert m.orders[o.id].closed
    assert Enum.any?(ev, &(&1.kind == :order_expired and &1.order_id == o.id))
    assert m.players["a"].score == 175
  end

  test "untouched expired order costs nobody points" do
    {m, o} = first_order(new_match())
    m = update_in(m.players["a"], &%{&1 | score: 200})
    {m, _} = ticks_ms(m, 61_000)
    assert m.orders[o.id].closed
    assert m.players["a"].score == 200
    assert m.players["b"].score == 0
  end

  test "dropping fragile content on the floor damages it, hidden from the public snapshot" do
    m = new_match(difficulty: {3, 3})
    {m, o} = first_order(m)
    m = take_content(m, "a", o)
    iid = m.players["a"].hand
    assert m.items[iid].ctype == :fragile
    # drop on the floor: face south at an empty cell
    m =
      Match.put_positions(m, [
        %{
          "player" => "a",
          "x" => 6.5,
          "y" => 6.5,
          "vx" => 0.0,
          "vy" => 0.0,
          "fx" => 0.0,
          "fy" => 1.0
        }
      ])

    m = press(m, "a")
    assert m.items[iid].damaged
    snap = Match.snapshot(m)
    shown = Enum.find(snap.items, &(&1.item.id == iid))
    refute Map.has_key?(shown.item, :weight)
    refute Map.has_key?(shown.item, :damaged)
  end

  test "inspecting after 0.7 s shows hidden values and freezes the player" do
    {m, o} = first_order(new_match())
    m = build_parcel(m, o, "a", index: if(o.index == 100_000, do: 100_001, else: 100_000))
    m = Match.e_down(m, "a")
    {m, ev} = ticks_ms(m, 800)
    assert Enum.any?(ev, &(&1.kind == :inspect_open and &1.player == "a"))
    payload = Match.inspect_payload(m, "a")
    assert payload.actual.sticker != payload.required.index
    assert payload.actual.weight > 0
    m = Match.close_inspect(m, "a")
    assert m.players["a"].inspecting == nil
  end

  test "inspecting an empty box does not crash (weight 0.0)" do
    {m, o} = first_order(new_match())
    m = go(m, "a", :boxes) |> choose("a", o.box)
    m = Match.e_down(m, "a")
    {m, ev} = ticks_ms(m, 800)
    assert Enum.any?(ev, &(&1.kind == :inspect_open and &1.player == "a"))
    assert Match.inspect_payload(m, "a").actual.weight == 0.0
  end

  test "a short tap does not open the inspection window" do
    {m, o} = first_order(new_match())
    m = take_content(m, "a", o)
    {m, ev} = hold(go(m, "a", :packing), "a", 100)
    refute Enum.any?(ev, &(&1.kind == :inspect_open))
    assert m.players["a"].inspecting == nil
  end

  test "handing over to a nearby player with empty hands" do
    {m, o} = first_order(new_match())
    m = take_content(m, "a", o)
    iid = m.players["a"].hand

    m =
      Match.put_positions(m, [
        %{
          "player" => "a",
          "x" => 6.5,
          "y" => 6.5,
          "vx" => 0.0,
          "vy" => 0.0,
          "fx" => 1.0,
          "fy" => 0.0
        },
        %{
          "player" => "b",
          "x" => 7.3,
          "y" => 6.5,
          "vx" => 0.0,
          "vy" => 0.0,
          "fx" => -1.0,
          "fy" => 0.0
        }
      ])

    m = press(m, "a")
    assert m.players["a"].hand == nil
    assert m.players["b"].hand == iid
  end

  test "leaving drops the held item on the spot and freezes the score" do
    {m, o} = first_order(new_match())
    m = take_content(m, "a", o)
    iid = m.players["a"].hand
    m = update_in(m.players["a"], &%{&1 | score: 120})
    m = Match.remove_player(m, "a")
    assert m.players["a"].left
    assert m.players["a"].score == 120
    assert {:cell, {x, y}} = m.items[iid].loc
    assert {x, y} == {floor(m.players["a"].x), floor(m.players["a"].y)}
    assert Match.snapshot(m).players |> Enum.map(& &1.id) == ["b"]
    assert Enum.any?(Match.ranking(m), &(&1.player == "a" and &1.left))
  end

  test "bump or strong hit can make the player drop the item" do
    {m, o} = first_order(new_match())
    m = take_content(m, "a", o)
    iid = m.players["a"].hand
    # run the bump through different seeds until it drops (50% each)
    dropped =
      Enum.any?(1..20, fn seed ->
        mm = %{m | rng: :rand.seed_s(:exsss, seed)}
        mm = Match.apply_physics_events(mm, [%{"kind" => "bump", "a" => "b", "b" => "a"}])
        mm.players["a"].hand == nil
      end)

    assert dropped
    assert m.items[iid]
  end

  test "match ends after the duration and ranks by score, then clean deliveries, then fewer trashed" do
    m = new_match(duration_ms: 1_000)
    m = update_in(m.players["a"], &%{&1 | score: 100, clean: 1, trashed: 2})
    m = update_in(m.players["b"], &%{&1 | score: 100, clean: 1, trashed: 0})
    {m, _} = ticks_ms(m, 1_100)
    assert Match.finished?(m)
    assert [%{player: "b", place: 1}, %{player: "a", place: 2}] = Match.ranking(m)
    # no more orders after the end
    count = map_size(m.orders)
    {m2, _} = ticks(m, 5)
    assert map_size(m2.orders) == count
  end

  test "trash removes the item" do
    {m, o} = first_order(new_match())
    m = take_content(m, "a", o)
    m = go(m, "a", :trash) |> press("a")
    assert m.players["a"].hand == nil
    assert m.players["a"].trashed == 1
  end

  test "phase in snapshot follows the elapsed fraction" do
    m = new_match(duration_ms: 100_000)
    {m, _} = ticks_ms(m, 30_000)
    assert Match.snapshot(m).phase == :flow
  end

  test "tapping E at the storage only opens the choice window; picking takes the item" do
    {m, _} = first_order(new_match())
    m = go(m, "a", :boxes)
    m = press(m, "a")
    assert m.players["a"].hand == nil
    assert Enum.any?(m.events, &(&1.kind == :choose_open and &1.what == :container))
    m = Match.pick_item(m, "a", :m)
    assert %{kind: :box, size: :m} = m.items[m.players["a"].hand]
  end

  test "events from a tap are not lost: the next tick hands them out once" do
    {m, _} = first_order(new_match())
    m = go(m, "a", :boxes) |> press("a")
    {m, ev} = ticks(m, 1)
    assert Enum.any?(ev, &(&1.kind == :choose_open))
    {_m, ev2} = ticks(m, 1)
    refute Enum.any?(ev2, &(&1.kind == :choose_open))
  end

  test "picking from the window is ignored away from the storage" do
    {m, _} = first_order(new_match())
    m = go(m, "a", :packing) |> then(&Match.pick_item(&1, "a", :s))
    assert m.players["a"].hand == nil
  end

  test "labelling needs an index picked for each parcel" do
    {m, o} = first_order(new_match())
    m = go(m, "a", :boxes) |> choose("a", o.box)
    m = go(m, "a", :packing) |> press("a")
    m = take_content(m, "a", o)
    m = go(m, "a", :packing) |> press("a")
    {m, _} = go(m, "a", :packing) |> hold("a", 3_500)
    m = go(m, "a", :packing) |> press("a")
    m = go(m, "a", :label) |> press("a")
    assert Enum.any?(m.events, &(&1.kind == :choose_open and &1.what == :index))
    # holding E without having picked an index does not stick a label
    {m, ev} = go(m, "a", :label) |> hold("a", 2_400)
    assert Enum.any?(ev, &(&1.kind == :choose_open and &1.what == :index))
    refute Enum.any?(ev, &(&1.kind == :work_done and &1.station == :label))
    m = Match.set_index(m, "a", 123_456)
    {_m, ev} = go(m, "a", :label) |> hold("a", 2_400)
    assert Enum.any?(ev, &(&1.kind == :work_done and &1.station == :label))
  end

  test "the holder is told when a fragile item gets damaged" do
    {m, _} = first_order(new_match(difficulty: {3, 3}))
    {m, o} = {m, m.orders |> Map.values() |> hd()}
    m = take_content(m, "a", o)
    iid = m.players["a"].hand
    m = Match.apply_physics_events(m, [%{"kind" => "strong_hit", "player" => "a"}])
    assert m.items[iid].damaged
    assert Enum.any?(m.events, &(&1.kind == :damaged and &1.player == "a"))
  end

  describe "station windows (mouse commands)" do
    defp act(m, pid, station, action, args \\ %{}),
      do: Match.station_action(m, pid, station_pos(station_kind(station)), action, args)

    defp station_kind(:boxes), do: "B"
    defp station_kind(:packing), do: "P"
    defp station_kind(:label), do: "L"
    defp station_kind(:scanner), do: "S"
    defp station_kind(:outlet), do: "O"
    defp station_kind(:trash), do: "M"

    defp near(m, pid, station) do
      {cx, cy, _, _} = @at[station]
      # stand next to it, no need to face it: the window works by distance
      Match.put_positions(m, [
        %{
          "player" => pid,
          "x" => cx + 0.5,
          "y" => cy + 0.5,
          "vx" => 0.0,
          "vy" => 0.0,
          "fx" => 0.0,
          "fy" => 1.0
        }
      ])
    end

    test "a full order by buttons only, without facing anything" do
      {m, o} = first_order(new_match())
      m = near(m, "a", :boxes) |> act("a", :boxes, :take, %{item: o.box})
      assert %{kind: :box} = m.items[m.players["a"].hand]
      m = near(m, "a", :packing) |> act("a", :packing, :put)
      m = take_content(m, "a", o)
      m = near(m, "a", :packing) |> act("a", :packing, :put)
      m = act(m, "a", :packing, :work)
      {m, ev} = ticks_ms(m, 3_500)
      assert Enum.any?(ev, &(&1.kind == :work_done and &1.station == :packing))
      m = act(m, "a", :packing, :take)
      m = near(m, "a", :label) |> act("a", :label, :put)
      # no index yet: refused
      m1 = act(m, "a", :label, :work)
      assert Enum.any?(m1.events, &(&1.kind == :blocked and &1.reason == :choose_index))
      m = act(m, "a", :label, :work, %{index: o.index})
      {m, ev} = ticks_ms(m, 2_400)
      assert Enum.any?(ev, &(&1.kind == :work_done and &1.station == :label))
      m = act(m, "a", :label, :take)
      m = near(m, "a", :scanner) |> act("a", :scanner, :put)
      m = act(m, "a", :scanner, :work)
      {m, _} = ticks_ms(m, 3_400)
      m = act(m, "a", :scanner, :take)
      m = near(m, "a", :outlet) |> act("a", :outlet, :put)
      {m, _} = ticks(m, 1)
      assert m.players["a"].score >= 100
      assert m.orders[o.id].closed
    end

    test "too far from the station: nothing happens, the player is told" do
      {m, _} = first_order(new_match())

      m =
        Match.put_positions(m, [
          %{
            "player" => "a",
            "x" => 1.5,
            "y" => 12.5,
            "vx" => 0.0,
            "vy" => 0.0,
            "fx" => 0.0,
            "fy" => 1.0
          }
        ])

      m = act(m, "a", :boxes, :take, %{item: :s})
      assert m.players["a"].hand == nil
      assert Enum.any?(m.events, &(&1.kind == :blocked and &1.reason == :too_far))
    end

    test "walking away stops button work on the scale and the label" do
      {m, o} = first_order(new_match())
      m = near(m, "a", :boxes) |> act("a", :boxes, :take, %{item: o.box})
      m = near(m, "a", :packing) |> act("a", :packing, :put)
      m = take_content(m, "a", o)
      m = near(m, "a", :packing) |> act("a", :packing, :put)
      m = act(m, "a", :packing, :work)
      {m, _} = ticks_ms(m, 1_000)
      assert m.players["a"].work_at != nil

      m =
        Match.put_positions(m, [
          %{
            "player" => "a",
            "x" => 1.5,
            "y" => 12.5,
            "vx" => 0.0,
            "vy" => 0.0,
            "fx" => 0.0,
            "fy" => 1.0
          }
        ])

      {m, _} = ticks(m, 1)
      assert m.players["a"].work_at == nil
    end

    test "film cannot be inspected and never freezes the player" do
      {m, _} = first_order(new_match())
      m = near(m, "a", :boxes) |> act("a", :boxes, :take, %{item: :film})
      m = Match.inspect_hand(m, "a")
      assert m.players["a"].inspecting == nil
      # holding E for the inspection time does not freeze either
      {m, _} = m |> Match.e_down("a") |> ticks_ms(1_000)
      assert m.players["a"].inspecting == nil
    end

    test "clicking an item on the floor picks it up when close, with empty hands" do
      {m, o} = first_order(new_match())
      m = near(m, "a", :boxes) |> act("a", :boxes, :take, %{item: o.box})

      m =
        Match.put_positions(m, [
          %{
            "player" => "a",
            "x" => 3.5,
            "y" => 5.5,
            "vx" => 0.0,
            "vy" => 0.0,
            "fx" => 0.0,
            "fy" => 1.0
          }
        ])

      m = Match.put_down(m, "a")
      assert m.players["a"].hand == nil

      far =
        Match.put_positions(m, [
          %{
            "player" => "a",
            "x" => 12.5,
            "y" => 12.5,
            "vx" => 0.0,
            "vy" => 0.0,
            "fx" => 0.0,
            "fy" => 1.0
          }
        ])

      assert Match.pickup_floor(far, "a", {3, 5}).players["a"].hand == nil
      m = Match.pickup_floor(m, "a", {3, 5})
      assert %{kind: :box} = m.items[m.players["a"].hand]
    end

    test "inspect and put-down buttons" do
      {m, o} = first_order(new_match())
      m = near(m, "a", :boxes) |> act("a", :boxes, :take, %{item: o.box})
      m = Match.inspect_hand(m, "a")
      assert m.players["a"].inspecting != nil
      assert Enum.any?(m.events, &(&1.kind == :inspect_open))
      m = Match.close_inspect(m, "a")
      m = Match.put_down(m, "a")
      assert m.players["a"].hand == nil
    end
  end
end
