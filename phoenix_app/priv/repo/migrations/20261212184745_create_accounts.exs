defmodule PhoenixApp.Repo.Migrations.CreateAccounts do
  use Ecto.Migration

  def change do
    create table(:users) do
      add :nick, :string, null: false
      # lower-cased nick: nicknames are unique regardless of case
      add :nick_key, :string, null: false
      add :password_hash, :string, null: false
      add :total_points, :bigint, null: false, default: 0
      timestamps(type: :utc_datetime)
    end

    create unique_index(:users, [:nick_key])
    create index(:users, [:total_points])

    create table(:matches) do
      add :room_code, :string, null: false
      add :duration_ms, :integer, null: false
      add :map, :string, null: false
      timestamps(type: :utc_datetime, updated_at: false)
    end

    create table(:match_scores) do
      add :match_id, references(:matches, on_delete: :delete_all), null: false
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :score, :integer, null: false
      add :place, :integer, null: false
      add :left_early, :boolean, null: false, default: false
      timestamps(type: :utc_datetime, updated_at: false)
    end

    create index(:match_scores, [:user_id])
    create unique_index(:match_scores, [:match_id, :user_id])
  end
end
