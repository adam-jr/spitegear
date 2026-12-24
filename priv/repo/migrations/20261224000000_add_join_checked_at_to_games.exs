defmodule Spitegear.Repo.Migrations.AddJoinCheckedAtToGames do
  use Ecto.Migration

  def change do
    alter table(:games) do
      add :join_checked_at, :utc_datetime
    end
  end
end
