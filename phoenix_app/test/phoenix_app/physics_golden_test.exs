defmodule PhoenixApp.PhysicsGoldenTest do
  use ExUnit.Case, async: false

  alias PhoenixApp.{Physics.Nif, PhysicsScenario}

  @golden Path.expand("../fixtures/physics_golden.json", __DIR__)

  # Floats are compared with a tolerance; everything else exactly.
  defp same?(a, b) when is_float(a) and is_number(b), do: abs(a - b) < 1.0e-4
  defp same?(a, b) when is_integer(a) and is_float(b), do: same?(a * 1.0, b)

  defp same?(a, b) when is_map(a) and is_map(b),
    do:
      map_size(a) == map_size(b) and
        Enum.all?(a, fn {k, v} -> Map.has_key?(b, k) and same?(v, b[k]) end)

  defp same?(a, b) when is_list(a) and is_list(b),
    do: length(a) == length(b) and Enum.all?(Enum.zip(a, b), fn {x, y} -> same?(x, y) end)

  defp same?(a, b), do: a == b

  defp first_diff(%{"spawn" => s1, "ticks" => t1}, %{"spawn" => s2, "ticks" => t2}) do
    cond do
      not same?(s1, s2) -> {:spawn, s1, s2}
      true -> Enum.zip(t1, t2) |> Enum.find(fn {x, y} -> not same?(x, y) end)
    end
  end

  defp normalized(run), do: run |> Jason.encode!() |> Jason.decode!()

  test "the NIF reproduces the recorded golden scenario" do
    golden = @golden |> File.read!() |> Jason.decode!()
    actual = normalized(PhysicsScenario.run(Nif))
    assert first_diff(actual, golden) == nil
    # the scenario really exercises collisions
    assert golden["ticks"] |> Enum.flat_map(& &1["events"]) |> Enum.any?(&(&1["kind"] == "bump"))
  end
end
