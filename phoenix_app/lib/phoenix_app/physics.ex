defmodule PhoenixApp.Physics do
  @moduledoc """
  Physics behaviour and facade. The implementation is `PhoenixApp.Physics.Nif`: a Rust
  world inside the VM (Rustler resource, one per room, held in the room's state).
  `config :phoenix_app, :physics_impl` can substitute another module (tests, experiments).

  Bodies and events are maps with string keys, exactly what `Game.Match` consumes
  (`"player"`, `"x"`, `"y"`, …, `"ack"`; events with `"kind"`).
  """

  @type world :: term()
  @type body :: %{required(String.t()) => term()}

  @callback load_map(text :: String.t(), max_players :: pos_integer()) ::
              {:ok, map()} | {:error, term()}
  @callback new_world(
              code :: String.t(),
              text :: String.t(),
              max_players :: pos_integer(),
              seed :: non_neg_integer(),
              dt :: float()
            ) :: {:ok, world()} | {:error, term()}
  @callback add_player(world(), id :: String.t()) :: {:ok, body()} | {:error, term()}
  @callback remove_player(world(), id :: String.t()) :: :ok
  @callback step(world(), inputs :: [map()]) ::
              {:ok, %{players: [body()], events: [map()]}} | {:error, term()}
  @callback destroy(world()) :: :ok

  def impl, do: Application.get_env(:phoenix_app, :physics_impl, PhoenixApp.Physics.Nif)

  @doc "Ticks per second: the single source of truth for room tick and physics `dt`."
  def tick_rate, do: Application.get_env(:phoenix_app, :tick_rate, 20)
  def dt, do: 1.0 / tick_rate()

  def load_map(text, max), do: impl().load_map(text, max)
  def new_world(code, text, max, seed), do: impl().new_world(code, text, max, seed, dt())
  def add_player(world, id), do: impl().add_player(world, id)
  def remove_player(world, id), do: impl().remove_player(world, id)
  def step(world, inputs), do: impl().step(world, inputs)
  def destroy(world), do: impl().destroy(world)
end
