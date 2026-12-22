defmodule PhoenixApp.Accounts.MatchScore do
  use Ecto.Schema

  schema "match_scores" do
    field :match_id, :integer
    field :user_id, :integer
    field :score, :integer
    field :place, :integer
    field :left_early, :boolean, default: false
    timestamps(type: :utc_datetime, updated_at: false)
  end
end
