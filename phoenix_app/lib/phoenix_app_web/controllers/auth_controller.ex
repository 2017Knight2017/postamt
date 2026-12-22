defmodule PhoenixAppWeb.AuthController do
  use PhoenixAppWeb, :controller

  alias PhoenixApp.Accounts

  def register(conn, params) do
    case Accounts.register(Map.take(params, ["nick", "password"])) do
      {:ok, user} ->
        conn |> put_status(:created) |> json(session(user))

      {:error, changeset} ->
        conn
        |> put_status(:unprocessable_entity)
        |> json(%{error: "invalid", fields: errors(changeset)})
    end
  end

  def login(conn, %{"nick" => nick, "password" => password}) do
    case Accounts.authenticate(nick, password) do
      {:ok, user} -> json(conn, session(user))
      {:error, _} -> conn |> put_status(:unauthorized) |> json(%{error: "invalid_credentials"})
    end
  end

  def login(conn, _), do: conn |> put_status(:unprocessable_entity) |> json(%{error: "invalid"})

  def me(conn, _params) do
    with ["Bearer " <> token] <- get_req_header(conn, "authorization"),
         {:ok, user} <- Accounts.verify_token(token) do
      json(conn, %{user: public(user)})
    else
      _ -> conn |> put_status(:unauthorized) |> json(%{error: "unauthorized"})
    end
  end

  defp session(user), do: %{token: Accounts.sign_token(user), user: public(user)}
  defp public(user), do: %{id: user.id, nick: user.nick, total_points: user.total_points}

  defp errors(changeset) do
    Ecto.Changeset.traverse_errors(changeset, fn {msg, opts} ->
      Regex.replace(~r"%{(\w+)}", msg, fn _, key ->
        opts |> Keyword.get(String.to_existing_atom(key), key) |> to_string()
      end)
    end)
  end
end
