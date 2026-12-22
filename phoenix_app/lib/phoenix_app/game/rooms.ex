defmodule PhoenixApp.Game.Rooms do
  @moduledoc "Context for rooms: create, find, join the random public room."

  alias PhoenixApp.Game.Room

  @alphabet ~c"ABCDEFGHJKLMNPQRSTUVWXYZ23456789"

  @doc "Start an empty room owned by `owner_id`; the owner then joins through the room channel."
  def create(owner_id) do
    code = generate_code()

    case DynamicSupervisor.start_child(
           PhoenixApp.RoomSupervisor,
           {Room, code: code, owner: owner_id}
         ) do
      {:ok, _pid} -> {:ok, code}
      {:error, reason} -> {:error, reason}
    end
  end

  def exists?(code), do: Registry.lookup(PhoenixApp.RoomRegistry, normalize(code)) != []

  def normalize(code), do: code |> to_string() |> String.trim() |> String.upcase()

  @doc "Random public room from the 10 with the smallest shortage (closest to full), lobby only."
  def random_public do
    candidates =
      for {code, _pid} <- list_codes(),
          {:ok, info} <- [safe_info(code)],
          info.public and info.phase == :lobby and info.players < info.settings.max_players do
        {info.settings.max_players - info.players, code}
      end

    case candidates |> Enum.sort() |> Enum.take(10) do
      [] -> nil
      list -> list |> Enum.random() |> elem(1)
    end
  end

  def list_codes do
    Registry.select(PhoenixApp.RoomRegistry, [{{:"$1", :"$2", :_}, [], [{{:"$1", :"$2"}}]}])
  end

  defp safe_info(code) do
    Room.info(code)
  catch
    :exit, _ -> :error
  end

  defp generate_code do
    code = for _ <- 1..5, into: "", do: <<Enum.random(@alphabet)>>
    if exists?(code), do: generate_code(), else: code
  end
end
