defmodule PhoenixAppWeb.PageController do
  use PhoenixAppWeb, :controller

  @doc """
  Serves the client shell. The small prediction module (`predictor_bg.wasm`) is cached by
  the browser per version, so the page carries a version token (mtime + size of that file).
  """
  def index(conn, _params) do
    conn
    |> put_resp_content_type("text/html")
    |> put_resp_header("cache-control", "no-cache")
    |> send_resp(200, shell() |> String.replace("__WASM_VERSION__", wasm_version()))
  end

  defp shell do
    path = Application.app_dir(:phoenix_app, "priv/static/index.html")

    case File.read(path) do
      {:ok, html} ->
        html

      {:error, _} ->
        "<!doctype html><title>Postamt</title><p>Client not built (run <code>mix assets.build</code>)."
    end
  end

  defp wasm_version do
    path = Application.app_dir(:phoenix_app, "priv/static/wasm/predictor_bg.wasm")

    case File.stat(path, time: :posix) do
      {:ok, %{mtime: m, size: s}} -> "#{m}-#{s}"
      {:error, _} -> "none"
    end
  end
end
