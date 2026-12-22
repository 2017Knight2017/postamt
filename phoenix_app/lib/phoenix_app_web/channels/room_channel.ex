defmodule PhoenixAppWeb.RoomChannel do
  @moduledoc "Per-room game channel: joins the room process, relays inputs and pushes private events."
  use Phoenix.Channel

  alias PhoenixApp.Game.Room
  alias PhoenixAppWeb.LobbyChannel

  @impl true
  def join("room:" <> code, params, socket) do
    pid = socket.assigns.player_id

    user = socket.assigns.user
    # a signed-in player always plays under the account nick
    params = if user, do: Map.put(params, "nick", user.nick), else: params

    with {:ok, nick, appearance} <- LobbyChannel.profile(params),
         {:ok, info} <- Room.join(code, pid, nick, appearance, self(), user && user.id) do
      if user, do: PhoenixApp.Online.track(user)
      {:ok, Map.put(info, :you, pid), assign(socket, :code, code)}
    else
      {:error, reason} -> {:error, %{reason: reason_text(reason)}}
    end
  end

  @impl true
  def handle_in("input", %{"seq" => seq} = p, socket) when is_integer(seq) do
    cmd = %{
      "seq" => seq,
      "dx" => num(p["dx"]),
      "dy" => num(p["dy"]),
      "dash" => p["dash"] == true
    }

    Room.input(socket.assigns.code, socket.assigns.player_id, cmd)
    {:noreply, socket}
  end

  def handle_in("e_down", _, socket), do: relay(socket, &Room.e_down/2)
  def handle_in("e_up", _, socket), do: relay(socket, &Room.e_up/2)
  def handle_in("inspect_close", _, socket), do: relay(socket, &Room.inspect_close/2)

  def handle_in("choice", %{"item" => item}, socket) when is_binary(item) do
    case item do
      i when i in ~w(envelope s m l film) ->
        Room.choice(socket.assigns.code, socket.assigns.player_id, String.to_existing_atom(i))

      _ ->
        :ok
    end

    {:noreply, socket}
  end

  def handle_in("pick", %{"item" => item}, socket) when item in ~w(envelope s m l film) do
    Room.pick(socket.assigns.code, socket.assigns.player_id, String.to_existing_atom(item))
    {:noreply, socket}
  end

  # a button in a station window: take / put / work / stop at the station on cell (x, y)
  def handle_in("station", %{"x" => x, "y" => y, "action" => action} = p, socket)
      when is_integer(x) and is_integer(y) and action in ~w(take put work stop) do
    args =
      %{}
      |> put_item(p["item"])
      |> put_index(p["index"])

    Room.station(
      socket.assigns.code,
      socket.assigns.player_id,
      {x, y},
      String.to_existing_atom(action),
      args
    )

    {:noreply, socket}
  end

  def handle_in("pickup", %{"x" => x, "y" => y}, socket) when is_integer(x) and is_integer(y) do
    Room.pickup(socket.assigns.code, socket.assigns.player_id, {x, y})
    {:noreply, socket}
  end

  def handle_in("inspect_hand", _, socket), do: relay(socket, &Room.inspect_hand/2)
  def handle_in("put_down", _, socket), do: relay(socket, &Room.put_down/2)

  def handle_in("index", %{"i" => i}, socket) when is_integer(i) do
    Room.index(socket.assigns.code, socket.assigns.player_id, i)
    {:noreply, socket}
  end

  def handle_in("start", _, socket),
    do: respond(socket, Room.start_match(socket.assigns.code, socket.assigns.player_id))

  def handle_in("cancel_start", _, socket),
    do: respond(socket, Room.cancel_start(socket.assigns.code, socket.assigns.player_id))

  def handle_in("back_to_lobby", _, socket),
    do: respond(socket, Room.back_to_lobby(socket.assigns.code, socket.assigns.player_id))

  def handle_in("settings", params, socket) when is_map(params),
    do:
      respond(socket, Room.update_settings(socket.assigns.code, socket.assigns.player_id, params))

  def handle_in(_event, _params, socket), do: {:noreply, socket}

  @impl true
  def handle_info({:private_event, ev}, socket) do
    push(socket, "private_event", ev)
    {:noreply, socket}
  end

  def handle_info({:inspect, payload}, socket) do
    push(socket, "inspect", payload)
    {:noreply, socket}
  end

  def handle_info(_msg, socket), do: {:noreply, socket}

  @impl true
  def terminate(_reason, socket) do
    if code = socket.assigns[:code], do: Room.leave(code, socket.assigns.player_id)
    :ok
  end

  defp relay(socket, fun) do
    fun.(socket.assigns.code, socket.assigns.player_id)
    {:noreply, socket}
  end

  defp respond(socket, :ok), do: {:reply, :ok, socket}
  defp respond(socket, {:ok, data}), do: {:reply, {:ok, data}, socket}

  defp respond(socket, {:error, reason}),
    do: {:reply, {:error, %{reason: reason_text(reason)}}, socket}

  defp put_item(args, i) when i in ~w(envelope s m l film),
    do: Map.put(args, :item, String.to_existing_atom(i))

  defp put_item(args, i) when is_integer(i), do: Map.put(args, :item, i)
  defp put_item(args, _), do: args

  defp put_index(args, i) when is_integer(i), do: Map.put(args, :index, i)
  defp put_index(args, _), do: args

  defp num(n) when is_number(n), do: n * 1.0
  defp num(_), do: 0.0

  defp reason_text(r) when is_atom(r), do: Atom.to_string(r)
  defp reason_text(r), do: inspect(r)
end
