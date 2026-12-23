defmodule Spitegear.Worker.SlackGamePoller do
  @moduledoc """
  Watches the `:spitegear` Slack channel for wargear.net invite links and
  starts tracking each new game via `Games.track_new_game/1`.

  Every poll re-reads a fixed window of recent messages instead of keeping a
  cursor. Games already in the database are skipped, so re-reading is harmless,
  and links posted while the app was down are picked up on the next poll.

  Only runs when `config :spitegear, :poll_slack_for_games` is `true`.
  """

  use GenServer

  alias Spitegear.Games
  alias Spitegear.Slack.API
  alias Spitegear.Slack.GameLink

  require Logger

  @channel :spitegear
  @interval :timer.seconds(60)
  # Also spaces out restarts, so repeated crashes (e.g. the database is down)
  # can't exceed the supervisor's restart limit and stop the whole app.
  @initial_delay :timer.seconds(10)
  @lookback_seconds 2 * 24 * 60 * 60

  # Errors go to Slack alerts, so only raise one once an outage has lasted.
  @alert_after_failures 5

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @impl true
  def init(_opts) do
    if Application.get_env(:spitegear, :poll_slack_for_games, false) do
      Logger.info("#{__MODULE__} watching ##{@channel} every #{div(@interval, 1000)} second(s)")
      Process.send_after(self(), :poll, @initial_delay)
      {:ok, %{failures: 0}}
    else
      :ignore
    end
  end

  @impl true
  def handle_info(:poll, state) do
    failures =
      case check_for_games() do
        :ok -> 0
        {:error, reason} -> log_failure(reason, state.failures + 1)
      end

    Process.send_after(self(), :poll, @interval)
    {:noreply, %{state | failures: failures}}
  end

  # Stray socket messages can land here after an HTTP call returns.
  def handle_info(_msg, state), do: {:noreply, state}

  @doc """
  Reads recent channel messages once and calls `track_game` with each game ID
  found, oldest first. Messages posted by bots are ignored.
  """
  @spec check_for_games((String.t() -> term())) :: :ok | {:error, term()}
  def check_for_games(track_game \\ &Games.track_new_game/1) do
    oldest = System.os_time(:second) - @lookback_seconds

    case API.new_messages(@channel, oldest) do
      {:ok, %{body: %{"ok" => true, "messages" => messages}}} ->
        messages
        |> Enum.reject(&Map.has_key?(&1, "bot_id"))
        |> Enum.sort_by(& &1["ts"])
        |> Enum.flat_map(&GameLink.game_ids(&1["text"]))
        |> Enum.uniq()
        |> Enum.each(track_game)

      {:ok, %{body: %{"ok" => false, "error" => error}}} ->
        {:error, error}

      {:ok, %{status: status}} ->
        {:error, {:http, status}}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp log_failure(reason, failures) do
    level = if failures == @alert_after_failures, do: :error, else: :warning

    Logger.log(
      level,
      "#{__MODULE__} failed to read ##{@channel} (#{failures} consecutive failure(s)): #{inspect(reason)}"
    )

    failures
  end
end
