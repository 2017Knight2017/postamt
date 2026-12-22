defmodule PhoenixApp.Game.Orders do
  @moduledoc """
  Pure order rules: levels, phases, generation, scoring (design document,
  "Заказы и фазы матча" / "Условия победы и подсчёт очков"). All numbers are the
  document's starting values and live here so they can be tuned in one place.
  """

  @sizes_order [:envelope, :s, :m, :l]

  @levels %{
    1 => %{base_points: 100, base_time_ms: 60_000, weigh: false},
    2 => %{base_points: 150, base_time_ms: 75_000, weigh: true},
    3 => %{base_points: 200, base_time_ms: 90_000, weigh: true},
    4 => %{base_points: 300, base_time_ms: 100_000, weigh: true}
  }

  @phases [
    {0.25, :warmup, 20_000, 0.10},
    {0.75, :flow, 14_000, 0.20},
    {1.01, :chaos, 9_000, 0.35}
  ]

  @op_ms %{
    packing: 3_000,
    film_extra: 2_000,
    scale: 2_000,
    label: 2_000,
    scanner: 3_000,
    inspect: 700
  }

  def level(l), do: Map.fetch!(@levels, l)

  @doc "Default time for an order of each level, in seconds (the room setting's starting values)."
  def default_times_s, do: Map.new(@levels, fn {l, c} -> {l, div(c.base_time_ms, 1000)} end)
  def op_ms, do: @op_ms
  def regions, do: 1..6

  @doc "Phase for elapsed/total (0.0..1.0): {name, base_interval_ms, urgent_share}."
  def phase(fraction) do
    {_, name, interval, urgent} = Enum.find(@phases, fn {limit, _, _, _} -> fraction < limit end)
    {name, interval, urgent}
  end

  @doc "Interval between orders: base for 4 players, inversely proportional to player count, min 3 s."
  def interval_ms(base_interval, players) do
    players = max(players, 1)
    max(3_000, round(base_interval * 4 / players))
  end

  @doc "Max simultaneously active orders: players + 2 (also limited by free counters elsewhere)."
  def max_active(players), do: players + 2

  @doc """
  Build a new order. Randomness is drawn from a state seeded with `seed` (an integer),
  so the same seed always gives the same order.
  """
  def build(id, level, urgent?, now_ms, counter, seed, base_time_ms \\ nil)
      when is_integer(seed) do
    st = :rand.seed_s(:exsss, seed)
    {spec, st} = spec_for(level, st)
    cfg = level(level)
    base = base_time_ms || cfg.base_time_ms
    total = if urgent?, do: round(base * 0.6), else: base

    {contents, st} =
      Enum.map_reduce(spec, st, fn %{size: size} = s, st ->
        {u, st} = :rand.uniform_s(st)
        {Map.put(s, :weight, weight_for(size, u)), st}
      end)

    sum = contents |> Enum.map(& &1.weight) |> Enum.sum()

    limit =
      cond do
        not cfg.weigh -> nil
        level == 4 -> Float.ceil(sum * 1.08, 1)
        true -> Float.ceil(sum * 1.25, 1)
      end

    # six-digit sticker index, never starting with 0
    {n, _st} = :rand.uniform_s(900_000, st)
    index = 99_999 + n

    %{
      id: id,
      level: level,
      urgent: urgent?,
      contents: contents,
      weight_limit: limit,
      index: index,
      created_at: now_ms,
      total_ms: total,
      deadline: now_ms + total,
      counter: counter,
      closed: false,
      box: box_size(contents),
      film: Enum.any?(contents, &(&1.ctype == :fragile))
    }
  end

  defp choose(list, st) do
    {i, st} = :rand.uniform_s(length(list), st)
    {Enum.at(list, i - 1), st}
  end

  defp spec_for(1, st) do
    {size, st} = choose([:envelope, :s], st)
    {[%{ctype: :normal, size: size}], st}
  end

  defp spec_for(2, st) do
    {size, st} = choose([:s, :m], st)
    {[%{ctype: :normal, size: size}], st}
  end

  defp spec_for(3, st) do
    {size, st} = choose([:m, :l], st)
    {[%{ctype: :fragile, size: size}], st}
  end

  defp spec_for(4, st) do
    {a, st} = choose([:s, :m], st)
    {b, st} = choose([:s, :m], st)
    {[%{ctype: :fragile, size: a}, %{ctype: :fragile, size: b}], st}
  end

  defp weight_for(:envelope, u), do: Float.round(0.1 + u * 0.3, 1)
  defp weight_for(:s, u), do: Float.round(1.0 + u * 2.0, 1)
  defp weight_for(:m, u), do: Float.round(3.0 + u * 5.0, 1)
  defp weight_for(:l, u), do: Float.round(8.0 + u * 7.0, 1)

  @doc "Box that fits the contents: envelope for a lone document, same size for one item, one size up for two (cap L)."
  def box_size([%{size: size}]), do: size

  def box_size(contents) do
    idx =
      contents |> Enum.map(&Enum.find_index(@sizes_order, fn s -> s == &1.size end)) |> Enum.max()

    Enum.at(@sizes_order, min(idx + 1, 3))
  end

  @doc "Steps required by level (after packing): weighing only from level 2."
  def needs_weighing?(level), do: level(level).weigh

  @doc """
  Points for a correct delivery.
  `remaining_fraction` = time left / total (0..1); `streak` = clean deliveries in a row before this one.
  """
  def points(level, urgent?, remaining_fraction, streak) do
    base = level(level).base_points
    speed = 0.5 * clamp(remaining_fraction, 0.0, 1.0)
    series = min(0.1 * streak, 0.5)
    mult = if urgent?, do: 1.5, else: 1.0
    round(base * (1 + speed + series) * mult)
  end

  def error_penalty(level), do: round(level(level).base_points * 0.5)
  def expiry_penalty(level), do: round(level(level).base_points * 0.25)

  defp clamp(v, lo, hi), do: v |> max(lo) |> min(hi)
end
