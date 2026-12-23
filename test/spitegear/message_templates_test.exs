defmodule Spitegear.MessageTemplatesTest do
  @moduledoc false
  use Spitegear.DataCase

  alias Spitegear.Game
  alias Spitegear.MessageTemplates
  alias Spitegear.Repo
  alias Spitegear.Slack.API

  Code.require_file(
    "priv/repo/migrations/20261223000000_clear_template_overrides_for_lotr_defaults.exs"
  )

  alias Spitegear.Repo.Migrations.ClearTemplateOverridesForLotrDefaults, as: Migration

  describe "LOTR defaults" do
    test "are used when a game has no overrides" do
      player = %{slack_name: "@pip"}

      assert MessageTemplates.player_moving(player, "1") == "pip is continuing his journey..."
      assert MessageTemplates.player_died(player, "1", "Map") =~ "<@pip> was felled in"

      turn = %{reminders: 0, game_id: "1"}
      assert MessageTemplates.kind_reminder(turn, "@pip", "Map") =~ "Fly, you fool! <@pip>"
    end

    test "give each reminder its character" do
      assert %{name: "Mr. Frodo"} = MessageTemplates.get_sender(:kind_reminder_2, "1")
      assert %{name: "Sam"} = MessageTemplates.get_sender(:kind_reminder_3, "1")
      assert %{name: "Theoden"} = MessageTemplates.get_sender("kind_reminder_4", "1")
    end

    test "keep the bot name where only the image was changed" do
      sender = MessageTemplates.get_sender(:next_turn, "1")

      assert sender.name == API.default_sender().name
      assert sender.icon_url =~ "sndcdn.com"
    end

    test "fall back to the bot identity for other messages" do
      assert MessageTemplates.get_sender(:player_died, "1") == API.default_sender()
    end

    test "can still be overridden per game" do
      MessageTemplates.put_sender(:kind_reminder_3, "Pippin", "", "1")

      sender = MessageTemplates.get_sender(:kind_reminder_3, "1")
      assert sender.name == "Pippin"
      assert sender.icon_url == MessageTemplates.default_sender(:kind_reminder_3).icon_url
    end
  end

  describe "clearing old overrides" do
    test "removes global and in-progress overrides, keeping finished games'" do
      Repo.insert!(%Game{game_id: "active"})
      Repo.insert!(%Game{game_id: "done", finished: "2026-06-01"})

      for game_id <- [nil, "active", "done"] do
        MessageTemplates.put(:player_moving, "custom", game_id)
      end

      Repo.query!(Migration.delete_sql())

      refute MessageTemplates.get_exact(:player_moving, nil)
      refute MessageTemplates.get_exact(:player_moving, "active")
      assert MessageTemplates.get_exact(:player_moving, "done")
    end
  end
end
