defmodule PhoenixApp.Game.OrdersTest do
  use ExUnit.Case, async: true
  alias PhoenixApp.Game.Orders

  test "phases follow the elapsed fraction" do
    assert {:warmup, 20_000, 0.10} = Orders.phase(0.0)
    assert {:warmup, _, _} = Orders.phase(0.249)
    assert {:flow, 14_000, 0.20} = Orders.phase(0.25)
    assert {:flow, _, _} = Orders.phase(0.749)
    assert {:chaos, 9_000, 0.35} = Orders.phase(0.75)
    assert {:chaos, _, _} = Orders.phase(1.0)
  end

  test "interval scales inversely with players, min 3 s" do
    assert Orders.interval_ms(20_000, 4) == 20_000
    assert Orders.interval_ms(20_000, 2) == 40_000
    assert Orders.interval_ms(20_000, 8) == 10_000
    assert Orders.interval_ms(9_000, 16) == 3_000
    assert Orders.interval_ms(9_000, 64) == 3_000
  end

  test "max active orders is players + 2" do
    assert Orders.max_active(4) == 6
  end

  test "level 1 order: no weighing, 60 s, document or S" do
    o = Orders.build(1, 1, false, 1_000, {4, 3}, 7)
    assert o.weight_limit == nil
    assert o.deadline == 61_000
    assert o.box in [:envelope, :s]
    assert o.index in 100_000..999_999
    refute o.film
    refute Orders.needs_weighing?(1)
  end

  test "urgent orders have a 40% shorter deadline" do
    o = Orders.build(1, 2, true, 0, {4, 3}, 7)
    assert o.total_ms == 45_000
    assert o.urgent
  end

  test "level 3 is fragile and needs film; level 4 has two items, one size up" do
    o3 = Orders.build(1, 3, false, 0, {4, 3}, 7)
    assert o3.film
    assert o3.deadline == 90_000
    o4 = Orders.build(2, 4, false, 0, {4, 3}, 7)
    assert length(o4.contents) == 2
    assert o4.box in [:m, :l]
    assert o4.deadline == 100_000
    sum = o4.contents |> Enum.map(& &1.weight) |> Enum.sum()
    assert o4.weight_limit >= sum
    assert o4.weight_limit < sum * 1.2
  end

  test "same seed gives the same order, different seeds can differ" do
    a = Orders.build(1, 4, false, 0, {4, 3}, 5)
    assert a == Orders.build(1, 4, false, 0, {4, 3}, 5)
    seeds = for s <- 1..30, do: Orders.build(1, 2, false, 0, {4, 3}, s).contents
    assert length(Enum.uniq(seeds)) > 3
  end

  test "box size for two M items is capped at L" do
    assert Orders.box_size([%{size: :m}, %{size: :l}]) == :l
    assert Orders.box_size([%{size: :s}, %{size: :s}]) == :m
  end

  test "points: base x (1 + speed + streak) x urgent" do
    assert Orders.points(1, false, 0.0, 0) == 100
    assert Orders.points(1, false, 1.0, 0) == 150
    assert Orders.points(2, false, 0.5, 0) == round(150 * 1.25)
    assert Orders.points(1, false, 0.0, 3) == 130
    # streak bonus is capped at +0.5
    assert Orders.points(1, false, 0.0, 99) == 150
    assert Orders.points(1, true, 0.0, 0) == 150
    assert Orders.points(4, true, 1.0, 5) == round(300 * 2.0 * 1.5)
  end

  test "penalties are 50% for errors and 25% for expiry of base points" do
    assert Orders.error_penalty(2) == 75
    assert Orders.expiry_penalty(3) == 50
  end

  test "the time of an order follows the room setting; urgent ones get 60% of it" do
    normal = Orders.build(1, 2, false, 0, {0, 0}, 7, 30_000)
    urgent = Orders.build(2, 2, true, 0, {0, 0}, 7, 30_000)
    assert normal.total_ms == 30_000
    assert urgent.total_ms == 18_000
    assert Orders.build(3, 2, false, 0, {0, 0}, 7).total_ms == 75_000
  end
end
