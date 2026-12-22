defmodule PhoenixAppWeb.LobbyChannel do
  @moduledoc "Lobby: create room, join by code or random public room."
  use Phoenix.Channel

  alias PhoenixApp.Game.Rooms

  @impl true
  def join("lobby", _params, socket) do
    user = socket.assigns.user
    if user, do: PhoenixApp.Online.track(user)

    {:ok,
     %{
       player_id: socket.assigns.player_id,
       user: user && %{nick: user.nick, total_points: user.total_points},
       leaderboard: PhoenixApp.Online.leaderboard()
     }, socket}
  end

  @impl true
  def handle_in("create_room", params, socket) do
    with {:ok, _nick, _appearance} <- profile(params),
         {:ok, code} <- Rooms.create(socket.assigns.player_id) do
      {:reply, {:ok, %{code: code}}, socket}
    else
      {:error, reason} -> {:reply, {:error, %{reason: format(reason)}}, socket}
    end
  end

  def handle_in("find_room", params, socket) do
    code = params |> Map.get("code", "") |> Rooms.normalize()

    cond do
      code == "" ->
        case Rooms.random_public() do
          nil -> {:reply, {:error, %{reason: "no_public_rooms"}}, socket}
          found -> {:reply, {:ok, %{code: found}}, socket}
        end

      Rooms.exists?(code) ->
        {:reply, {:ok, %{code: code}}, socket}

      true ->
        {:reply, {:error, %{reason: "room_not_found"}}, socket}
    end
  end

  def handle_in(_event, _params, socket),
    do: {:reply, {:error, %{reason: "unknown_event"}}, socket}

  @doc false
  def profile(params) do
    nick =
      params
      |> Map.get("nick", "")
      |> to_string()
      |> String.replace(~r/[[:cntrl:]]/u, "")
      |> String.trim()

    appearance = Map.get(params, "appearance", "jack")

    cond do
      String.length(nick) not in 1..16 -> {:error, :bad_nick}
      appearance not in ~w(jack mike zombie emma) -> {:error, :bad_appearance}
      true -> {:ok, nick, appearance}
    end
  end

  defp format(reason) when is_atom(reason), do: Atom.to_string(reason)
  defp format(reason), do: inspect(reason)
end
