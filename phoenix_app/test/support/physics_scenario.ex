defmodule PhoenixApp.PhysicsScenario do
  @moduledoc """
  A fixed, deterministic physics scenario (3 players, 240 ticks, collisions, dashes,
  stale and missing inputs, a player leaving) that can be run against any
  `PhoenixApp.Physics` implementation. Its recorded output is the golden file.
  """

  @players ["a", "b", "c"]
  @dirs [{1.0, 0.0}, {0.0, 1.0}, {-1.0, 0.0}, {0.0, -1.0}, {0.7071, 0.7071}]

  def map_text, do: File.read!(Path.join(:code.priv_dir(:phoenix_app), "maps/test.map"))

  @doc "Run against `impl`; returns one entry per tick (rounded floats)."
  def run(impl, code \\ "GOLDN") do
    {:ok, world} = impl.new_world(code, map_text(), 4, 42, 0.05)

    spawn_rows =
      for id <- @players do
        {:ok, body} = impl.add_player(world, id)
        round_body(body)
      end

    rows =
      for t <- 1..240 do
        active = if t > 150, do: ["a", "c"], else: @players
        if t == 151, do: :ok = impl.remove_player(world, "b")

        inputs =
          for {id, i} <- Enum.with_index(@players), id in active, send?(id, t) do
            {dx, dy} = Enum.at(@dirs, rem(div(t + 13 * i, 20), 5))
            seq = if id == "a" and t == 50, do: 10, else: t
            %{"player" => id, "seq" => seq, "dx" => dx, "dy" => dy, "dash" => rem(t, 37) == i * 7}
          end

        {:ok, %{players: players, events: events}} = impl.step(world, inputs)

        %{
          "t" => t,
          "players" => Enum.map(players, &round_body/1),
          "events" => Enum.map(events, &round_ev/1)
        }
      end

    impl.destroy(world)
    %{"spawn" => spawn_rows, "ticks" => rows}
  end

  # player c's input is dropped every third tick: its held input must persist
  defp send?("c", t), do: rem(t, 3) != 0
  defp send?(_, _), do: true

  defp round_body(b), do: Map.new(b, fn {k, v} -> {k, rnd(v)} end)
  defp round_ev(e), do: Map.new(e, fn {k, v} -> {k, rnd(v)} end)
  defp rnd(v) when is_float(v), do: Float.round(v, 5)
  defp rnd(v), do: v
end
