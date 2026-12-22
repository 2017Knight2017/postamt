defmodule PhoenixApp.Physics.Native do
  @moduledoc "Raw Rustler bindings to `crates/physics-nif`. Use `PhoenixApp.Physics.Nif`, not this."
  mode =
    if Mix.env() == :prod or System.get_env("PHYSICS_NIF_RELEASE") == "1",
      do: :release,
      else: :debug

  use Rustler,
    otp_app: :phoenix_app,
    crate: "physics_nif",
    path: "../crates/physics-nif",
    mode: mode

  def load_map(_text, _max_players), do: :erlang.nif_error(:nif_not_loaded)
  def new_world(_map, _max_players, _seed, _dt), do: :erlang.nif_error(:nif_not_loaded)
  def add_body(_world, _id), do: :erlang.nif_error(:nif_not_loaded)
  def remove_body(_world, _id), do: :erlang.nif_error(:nif_not_loaded)
  def step(_world, _inputs), do: :erlang.nif_error(:nif_not_loaded)
  def destroy(_world), do: :erlang.nif_error(:nif_not_loaded)
end
