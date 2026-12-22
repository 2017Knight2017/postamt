defmodule PhoenixAppWeb.UserSocket do
  use Phoenix.Socket

  alias PhoenixApp.Accounts

  channel "room:*", PhoenixAppWeb.RoomChannel
  channel "lobby", PhoenixAppWeb.LobbyChannel

  # A valid account token signs the player in; anything else is a guest with a random id.
  # An invalid/expired token is not an error: the client simply plays as a guest.
  @impl true
  def connect(params, socket, _connect_info) do
    case params["token"] && Accounts.verify_token(params["token"]) do
      {:ok, user} ->
        {:ok,
         socket
         |> assign(:player_id, "u" <> Integer.to_string(user.id))
         |> assign(:user, %{id: user.id, nick: user.nick, total_points: user.total_points})}

      _ ->
        id = "g" <> Base.url_encode64(:crypto.strong_rand_bytes(9), padding: false)
        {:ok, socket |> assign(:player_id, id) |> assign(:user, nil)}
    end
  end

  @impl true
  def id(%{assigns: %{user: %{id: id}}}), do: "user:" <> Integer.to_string(id)
  def id(socket), do: "player:" <> socket.assigns.player_id
end
