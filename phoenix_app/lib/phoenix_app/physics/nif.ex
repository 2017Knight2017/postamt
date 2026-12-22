defmodule PhoenixApp.Physics.Nif do
  @moduledoc "In-VM physics: one Rust world (Rustler resource) per room, held in the room's state."
  @behaviour PhoenixApp.Physics

  alias PhoenixApp.Physics.Native

  @impl true
  def load_map(text, max) do
    case Native.load_map(text, max) do
      {:ok, json} -> {:ok, Jason.decode!(json)}
      {:error, _} = e -> e
    end
  end

  @impl true
  def new_world(_code, text, max, seed, dt), do: Native.new_world(text, max, seed, dt)

  @impl true
  def add_player(world, id) do
    case Native.add_body(world, id) do
      {:ok, body} -> {:ok, body_map(body)}
      {:error, _} = e -> e
    end
  end

  @impl true
  def remove_player(world, id) do
    {:ok, _removed} = Native.remove_body(world, id)
    :ok
  end

  @impl true
  def step(world, inputs) do
    cmds =
      for i <- inputs do
        {i["player"], i["seq"], i["dx"] * 1.0, i["dy"] * 1.0, i["dash"] == true}
      end

    case Native.step(world, cmds) do
      {:ok, {_tick, bodies, events}} ->
        {:ok, %{players: Enum.map(bodies, &body_map/1), events: Enum.map(events, &event_map/1)}}

      {:error, _} = e ->
        e
    end
  end

  @impl true
  def destroy(world) do
    Native.destroy(world)
    :ok
  end

  defp body_map({id, x, y, vx, vy, fx, fy, dash_cd, stun, dash_left, ack}) do
    %{
      "player" => id,
      "x" => x,
      "y" => y,
      "vx" => vx,
      "vy" => vy,
      "fx" => fx,
      "fy" => fy,
      "dash_cd" => dash_cd,
      "stun" => stun,
      "dashing" => dash_left > 0.0,
      "dash_left" => dash_left,
      "ack" => ack
    }
  end

  defp event_map({:bump, a, b}), do: %{"kind" => "bump", "a" => a, "b" => b}

  defp event_map({:strong_hit, id, speed}),
    do: %{"kind" => "strong_hit", "player" => id, "speed" => speed}
end
