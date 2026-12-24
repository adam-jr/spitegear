defmodule Spitegear.Slack.Message do
  @moduledoc false

  alias Spitegear.HTML.Player

  def blocks(:turn_stats, stats, game_id, rounds) do
    sorted = Enum.sort_by(stats, & &1.avg_seconds, :desc)
    last_idx = length(sorted) - 1

    shame_lines =
      sorted
      |> Enum.with_index()
      |> Enum.map_join("\n", fn {s, i} ->
        prefix =
          cond do
            i == 0 -> "🐢 "
            i == last_idx -> "⚡ "
            true -> "     "
          end

        "#{prefix}*#{s.player_name}* — avg #{format_duration(s.avg_seconds)}, fastest #{format_duration(s.fastest_seconds)}, slowest #{format_duration(s.slowest_seconds)}"
      end)

    [
      %{
        "type" => "header",
        "text" => %{
          "type" => "plain_text",
          "text" => "📊 Turn Shame — game ##{game_id} (#{rounds} rounds)"
        }
      },
      %{
        "type" => "section",
        "text" => %{"type" => "mrkdwn", "text" => shame_lines}
      }
    ]
  end

  # text/2
  def text(:game_started, game),
    do:
      "I wuv you, waiting to start #{game.name} https://www.wargear.net/games/view/#{game.game_id} 🧸💕"

  def text(:player_moving, player),
    do: "#{handle(player)} is taking their turn! 👀"

  def text(:next_turn, {player, game_id, round, turn_number, game_name}),
    do:
      "*Round #{round}, turn #{turn_number}* — <#{player.slack_name}>, you're up in <https://www.wargear.net/games/view/#{game_id}|#{game_name}>"

  # text/3
  def text(:kind_reminder, turn, game_name),
    do:
      "<#{turn.player.slack_name}> #{reminder_text(turn.reminders)} <https://www.wargear.net/games/view/#{turn.game_id}|#{game_name}>"

  def text(:cards_traded, name, last_card), do: "#{name} just traded for #{last_card} units"

  def text(:list_wins, player, wins) do
    lines =
      Enum.map_join(wins, "\n", fn win ->
        if win.game.utc_end_time do
          "<https://www.wargear.net/games/view/#{win.game.game_id}|*#{win.game.name}* - #{DateTime.to_date(win.game.utc_end_time)}>"
        else
          "<https://www.wargear.net/games/view/#{win.game.game_id}|*#{win.game.name}*>"
        end
      end)

    """
    *Games Won by #{player.name}: #{Enum.count(wins)}*
    #{lines}
    """
  end

  def text(:join_reminder, player_names, game_id, game_name) do
    mentions = Enum.map_join(player_names, " ", &mention/1)

    "#{mentions} still waiting on you to join <https://www.wargear.net/games/join/#{game_id}|#{game_name}>"
  end

  # text/4
  def text(:player_died, player, game_id, game_name),
    do:
      "<#{player.slack_name}> died in <https://www.wargear.net/games/view/#{game_id}|#{game_name}>"

  def text(:game_winners, players, game_id, game_name),
    do:
      "#{slack_names(players)} won <https://www.wargear.net/games/view/#{game_id}|#{game_name}>, huzzah #{winning_gif(game_id)} <@channel>"

  def text(:round_complete, game_id, round, game_name),
    do:
      "⚔️ Round #{round} complete — round #{round + 1} begins! <https://www.wargear.net/games/view/#{game_id}|#{game_name}>"

  def text(:turn_stats, stats, game_id, rounds) do
    lines =
      Enum.map_join(stats, "\n", fn s ->
        "#{s.player_name}: avg #{format_duration(s.avg_seconds)}, fastest #{format_duration(s.fastest_seconds)}, slowest #{format_duration(s.slowest_seconds)}"
      end)

    "*Turn stats after #{rounds} rounds — game ##{game_id}*\n#{lines}"
  end

  # Players without a known Slack handle are named, not mentioned.
  defp mention(player_name) do
    case Player.from_name(player_name) do
      %{slack_name: slack_name} -> "<#{slack_name}>"
      nil -> player_name
    end
  end

  defp format_duration(seconds) when seconds < 60, do: "#{seconds}s"

  defp format_duration(seconds) when seconds < 3600 do
    "#{div(seconds, 60)}m"
  end

  defp format_duration(seconds) do
    h = div(seconds, 3600)
    m = div(rem(seconds, 3600), 60)
    if m > 0, do: "#{h}h#{m}m", else: "#{h}h"
  end

  defp handle(player), do: String.trim_leading(player.slack_name, "@")

  defp slack_names(players) do
    Enum.map_join(players, " and ", &"<#{&1.slack_name}>")
  end

  defp winning_gif(_game_id) do
    "https://media.giphy.com/media/a0h7sAqON67nO/giphy.gif"
  end

  defp reminder_text(reminders) do
    case reminders do
      0 -> "I wuv you 🧸💕, can you go now?"
      1 -> "I wuv you 🧸💕, did you see that it's your turn still?"
      2 -> "I wuv you 🧸💕, you just gotta click the buttons, ok? 🧸💕"
      3 -> "I wuv you 🧸💕, you can always rest in the next game, or in the afterlife 🧸💕"
      _ -> "Strong bears also cry... strong bears also cry... 🧸"
    end
  end
end
