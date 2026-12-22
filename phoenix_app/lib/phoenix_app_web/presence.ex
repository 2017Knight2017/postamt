defmodule PhoenixAppWeb.Presence do
  @moduledoc "Who is online: one entry per signed-in account (key = user id), cleaned up when channel processes die."
  use Phoenix.Presence, otp_app: :phoenix_app, pubsub_server: PhoenixApp.PubSub
end
