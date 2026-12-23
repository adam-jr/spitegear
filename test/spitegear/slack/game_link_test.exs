defmodule Spitegear.Slack.GameLinkTest do
  use ExUnit.Case, async: true

  alias Spitegear.Slack.GameLink

  test "finds the game in a link as Slack formats it" do
    text =
      "<https://www.wargear.net/games/join/81559140|wargear.net/games/join/81559140>"

    assert GameLink.game_ids(text) == ["81559140"]
  end

  test "finds several games in order" do
    text = "wargear.net/games/join/2 and wargear.net/games/join/1"
    assert GameLink.game_ids(text) == ["2", "1"]
  end

  test "ignores other text and links to existing games" do
    assert GameLink.game_ids("https://www.wargear.net/games/view/81559140") == []
    assert GameLink.game_ids("whose turn is it") == []
    assert GameLink.game_ids(nil) == []
  end
end
