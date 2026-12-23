defmodule Spitegear.Repo.Migrations.ClearTemplateOverridesForLotrDefaults do
  use Ecto.Migration

  # The LOTR theme is now the code default. Saved overrides take priority over
  # it, so remove the global ones and those of games still in progress.
  # Finished games keep theirs.
  @delete_sql """
  DELETE FROM message_templates
  WHERE game_id IS NULL
     OR game_id IN (SELECT game_id FROM games WHERE finished IS NULL)
  """

  def delete_sql, do: @delete_sql

  def up, do: execute(@delete_sql)

  # The deleted overrides cannot be restored.
  def down, do: :ok
end
