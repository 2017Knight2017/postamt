defmodule PhoenixAppWeb.Router do
  use PhoenixAppWeb, :router

  pipeline :api do
    plug :accepts, ["json"]
  end

  # registration and login: 10 attempts per minute per IP
  pipeline :rate_limited do
    plug PhoenixAppWeb.RateLimit, bucket: "auth", limit: 10, window: 60
  end

  scope "/", PhoenixAppWeb do
    get "/", PageController, :index
  end

  scope "/api", PhoenixAppWeb do
    pipe_through :api
    get "/me", AuthController, :me
  end

  scope "/api", PhoenixAppWeb do
    pipe_through [:api, :rate_limited]
    post "/register", AuthController, :register
    post "/login", AuthController, :login
  end
end
