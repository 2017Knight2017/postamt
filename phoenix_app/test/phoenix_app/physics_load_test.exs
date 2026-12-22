defmodule PhoenixApp.PhysicsLoadTest do
  @moduledoc """
  Load test for the in-VM physics: 100 rooms x 4 players, each room stepped at 20 Hz by
  its own process (like the real room GenServers). Opt-in: `mix test --include load`.
  Budget: a tick is 50 ms.
  """
  use ExUnit.Case, async: false

  alias PhoenixApp.{Physics.Nif, PhysicsScenario}

  @moduletag :load
  @moduletag timeout: 120_000

  @rooms 100
  @seconds 15

  test "100 rooms x 4 players stay far below the 50 ms tick budget" do
    parent = self()
    text = PhysicsScenario.map_text()

    for r <- 1..@rooms do
      spawn_link(fn ->
        {:ok, w} = Nif.new_world("L#{r}", text, 4, r, 0.05)
        ids = for i <- 1..4, do: "p#{i}"
        for id <- ids, do: {:ok, _} = Nif.add_player(w, id)
        run_room(w, ids, parent, @seconds * 20)
      end)
    end

    results =
      for _ <- 1..@rooms,
          do:
            (receive do
               {:done, durs, late} -> {durs, late}
             end)

    durs = results |> Enum.flat_map(&elem(&1, 0)) |> Enum.sort()
    late = results |> Enum.map(&elem(&1, 1)) |> Enum.max()
    n = length(durs)
    pct = fn p -> Enum.at(durs, min(n - 1, floor(n * p))) end

    IO.puts(
      "\nphysics load: #{n} steps, step µs p50=#{pct.(0.5)} p99=#{pct.(0.99)} max=#{List.last(durs)}, " <>
        "worst tick lateness #{late} ms"
    )

    assert List.last(durs) < 5_000, "a single step took over 5 ms"
    assert late < 50
  end

  defp run_room(w, ids, parent, ticks) do
    start = System.monotonic_time(:millisecond)

    {durs, late} =
      Enum.reduce(1..ticks, {[], 0}, fn t, {durs, late} ->
        due = start + t * 50
        wait = due - System.monotonic_time(:millisecond)
        if wait > 0, do: Process.sleep(wait)
        late = max(late, System.monotonic_time(:millisecond) - due)

        inputs =
          for {id, i} <- Enum.with_index(ids),
              do: %{
                "player" => id,
                "seq" => t,
                "dx" => :math.cos(t / 10 + i),
                "dy" => :math.sin(t / 10 + i),
                "dash" => rem(t + i, 40) == 0
              }

        {us, {:ok, _}} = :timer.tc(fn -> Nif.step(w, inputs) end)
        {[us | durs], late}
      end)

    send(parent, {:done, durs, late})
  end
end
