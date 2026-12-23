defmodule Spitegear.Slack.GameLink do
  @moduledoc "Finds wargear.net game invite links in Slack message text."

  @pattern ~r|wargear\.net/games/join/(\d+)|

  @doc """
  Returns the unique game IDs invited to in `text`, in order of appearance.

  Slack renders a link as `<url|label>`, so one link usually matches twice.
  """
  @spec game_ids(String.t() | nil) :: [String.t()]
  def game_ids(nil), do: []

  def game_ids(text) do
    @pattern
    |> Regex.scan(text, capture: :all_but_first)
    |> List.flatten()
    |> Enum.uniq()
  end
end
