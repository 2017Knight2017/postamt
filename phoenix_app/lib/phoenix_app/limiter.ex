defmodule PhoenixApp.Limiter do
  @moduledoc "Rate limiting (Hammer, ETS backend, single node)."
  use Hammer, backend: :ets
end
