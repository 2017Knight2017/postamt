defmodule PhoenixApp.Accounts.User do
  use Ecto.Schema
  import Ecto.Changeset

  schema "users" do
    field :nick, :string
    field :nick_key, :string
    field :password, :string, virtual: true, redact: true
    field :password_hash, :string, redact: true
    field :total_points, :integer, default: 0

    timestamps(type: :utc_datetime)
  end

  @doc """
  Registration: nick (3–16 chars, letters/digits/space/_/-) and password (8–72 chars).
  The format and uniqueness messages are codes (`nick_chars`, `nick_taken`) that the client translates.
  """
  def registration_changeset(user, attrs) do
    user
    |> cast(attrs, [:nick, :password])
    |> update_change(:nick, &String.trim/1)
    |> validate_required([:nick, :password])
    |> validate_length(:nick, min: 3, max: 16)
    |> validate_format(:nick, ~r/^[\p{L}\p{N}_\- ]+$/u, message: "nick_chars")
    |> validate_length(:password, min: 8, max: 72)
    |> put_nick_key()
    |> unique_constraint(:nick_key,
      name: :users_nick_key_index,
      error_key: :nick,
      message: "nick_taken"
    )
    |> hash_password()
  end

  defp put_nick_key(changeset) do
    case get_change(changeset, :nick) do
      nil -> changeset
      nick -> put_change(changeset, :nick_key, String.downcase(nick))
    end
  end

  defp hash_password(%{valid?: true} = changeset) do
    case get_change(changeset, :password) do
      nil ->
        changeset

      password ->
        changeset
        |> put_change(:password_hash, Pbkdf2.hash_pwd_salt(password))
        |> delete_change(:password)
    end
  end

  defp hash_password(changeset), do: changeset
end
