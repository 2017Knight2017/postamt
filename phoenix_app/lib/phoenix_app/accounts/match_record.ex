defmodule PhoenixApp.Accounts.MatchRecord do
  use Ecto.Schema

  schema "matches" do
    field :room_code, :string
    field :duration_ms, :integer
    field :map, :string
    has_many :scores, PhoenixApp.Accounts.MatchScore, foreign_key: :match_id
    timestamps(type: :utc_datetime, updated_at: false)
  end
end
