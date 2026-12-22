defmodule PhoenixApp.Accounts do
  @moduledoc "Accounts, session tokens and match results (the persistent side of the game)."

  import Ecto.Query, only: [from: 2]

  alias Ecto.Multi
  alias PhoenixApp.Accounts.{MatchRecord, MatchScore, User}
  alias PhoenixApp.Repo

  @token_salt "postamt user token"
  @token_max_age 30 * 24 * 3600

  def register(attrs) do
    %User{} |> User.registration_changeset(attrs) |> Repo.insert()
  end

  @doc "The `limit` accounts with most lifetime points among `ids`."
  def top_by_points([], _limit), do: []

  def top_by_points(ids, limit) do
    Repo.all(
      from u in User,
        where: u.id in ^ids,
        order_by: [desc: u.total_points, asc: u.id],
        limit: ^limit,
        select: %{id: u.id, nick: u.nick, total_points: u.total_points}
    )
  end

  def get_user(id) when is_integer(id), do: Repo.get(User, id)
  def get_user(_), do: nil

  def authenticate(nick, password) when is_binary(nick) and is_binary(password) do
    user = Repo.get_by(User, nick_key: nick |> String.trim() |> String.downcase())

    cond do
      user && Pbkdf2.verify_pass(password, user.password_hash) ->
        {:ok, user}

      user ->
        {:error, :invalid_credentials}

      true ->
        # burn the same time as a real check so unknown nicks are not distinguishable
        Pbkdf2.no_user_verify()
        {:error, :invalid_credentials}
    end
  end

  def authenticate(_, _), do: {:error, :invalid_credentials}

  def sign_token(%User{id: id}), do: Phoenix.Token.sign(PhoenixAppWeb.Endpoint, @token_salt, id)

  def verify_token(token) when is_binary(token) do
    with {:ok, id} <-
           Phoenix.Token.verify(PhoenixAppWeb.Endpoint, @token_salt, token,
             max_age: @token_max_age
           ),
         %User{} = user <- get_user(id) do
      {:ok, user}
    else
      _ -> :error
    end
  end

  def verify_token(_), do: :error

  @doc """
  Store a finished match and add every authorised player's final score
  (including players who left early) to their lifetime points, atomically.

  `rows` come from `Match.ranking/1`; `users` maps player id → user id.
  Guests are skipped. Returns `{:ok, %{user_id => new_total}}`.
  """
  def record_match(room_code, settings, rows, users) do
    scored =
      for r <- rows,
          uid = users[r.player],
          uid != nil,
          do: %{user_id: uid, score: r.score, place: r.place, left: r.left}

    if scored == [] do
      {:ok, %{}}
    else
      multi =
        Multi.new()
        |> Multi.insert(:match, %MatchRecord{
          room_code: room_code,
          duration_ms: settings.duration_ms,
          map: settings.map
        })
        |> Multi.run(:scores, fn repo, %{match: m} ->
          now = DateTime.utc_now() |> DateTime.truncate(:second)

          entries =
            Enum.map(
              scored,
              &%{
                match_id: m.id,
                user_id: &1.user_id,
                score: &1.score,
                place: &1.place,
                left_early: &1.left,
                inserted_at: now
              }
            )

          {n, _} = repo.insert_all(MatchScore, entries, on_conflict: :nothing)
          {:ok, n}
        end)
        |> Multi.run(:totals, fn repo, _ ->
          totals =
            for s <- scored, into: %{} do
              {1, [total]} =
                repo.update_all(
                  from(u in User,
                    where: u.id == ^s.user_id,
                    select: u.total_points,
                    update: [inc: [total_points: ^s.score]]
                  ),
                  []
                )

              {s.user_id, total}
            end

          {:ok, totals}
        end)

      case Repo.transaction(multi) do
        {:ok, %{totals: totals}} -> {:ok, totals}
        {:error, _step, reason, _} -> {:error, reason}
      end
    end
  end

  def total_points(user_id) do
    case get_user(user_id) do
      nil -> 0
      u -> u.total_points
    end
  end
end
