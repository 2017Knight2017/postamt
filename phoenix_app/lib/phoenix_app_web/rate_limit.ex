defmodule PhoenixAppWeb.RateLimit do
  @moduledoc "Per-IP fixed-window rate limit plug (Hammer, ETS)."
  import Plug.Conn

  def init(opts), do: opts

  def call(conn, opts) do
    limit = Keyword.get(opts, :limit, 10)
    window = Keyword.get(opts, :window, 60)
    bucket = Keyword.get(opts, :bucket, "auth")
    key = "#{bucket}:#{conn.remote_ip |> :inet.ntoa() |> to_string()}"

    case PhoenixApp.Limiter.hit(key, :timer.seconds(window), limit) do
      {:allow, _count} ->
        conn

      {:deny, retry_ms} ->
        conn
        |> put_resp_header("retry-after", Integer.to_string(div(retry_ms, 1000) + 1))
        |> put_status(:too_many_requests)
        |> Phoenix.Controller.json(%{error: "too_many_requests"})
        |> halt()
    end
  end
end
