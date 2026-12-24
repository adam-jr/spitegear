defmodule Spitegear.Worker.JoinReminder do
  @moduledoc """
  Reminds invited players to join, every two hours, outside the quiet hours used
  by `GamePoller`.

  Covers unfinished games with no recorded turns. The join screen decides who is
  still awaited. The last check is stored on the game, so restarts don't repeat
  reminders. A game's first check is two hours after it was first tracked.

  Only runs when `config :spitegear, :remind_unjoined_players` is `true`.
  """

  use GenServer

  alias Spitegear.Games
  alias Spitegear.PubSub
  alias Spitegear.Slack.Message
  alias Spitegear.Wargear.HTTP.JoinScreen
  alias Spitegear.Worker.GamePoller

  require Logger

  @tick :timer.minutes(1)
  @reminder_interval_seconds 2 * 60 * 60

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @impl true
  def init(_opts) do
    if Application.get_env(:spitegear, :remind_unjoined_players, false) do
      Process.send_after(self(), :tick, @tick)
      {:ok, nil}
    else
      :ignore
    end
  end

  @impl true
  def handle_info(:tick, state) do
    send_due_reminders()
    Process.send_after(self(), :tick, @tick)
    {:noreply, state}
  end

  # Stray socket messages can land here after an HTTP call returns.
  def handle_info(_msg, state), do: {:noreply, state}

  @doc "Sends every join reminder due at `now`."
  @spec send_due_reminders(DateTime.t()) :: :ok
  def send_due_reminders(now \\ DateTime.utc_now()) do
    if not GamePoller.night?(now) do
      Games.list_unstarted_games()
      |> Enum.filter(&due?(&1, now))
      |> Enum.each(&remind(&1, now))
    end

    :ok
  end

  defp due?(game, now) do
    since = game.join_checked_at || DateTime.from_naive!(game.inserted_at, "Etc/UTC")
    DateTime.diff(now, since) >= @reminder_interval_seconds
  end

  defp remind(game, now) do
    # Recorded first, so a failing page is also retried only every two hours.
    {:ok, _} = Games.record_join_check(game, now)

    case JoinScreen.get(game.game_id) do
      {:ok, %{invited: []}} ->
        :ok

      {:ok, screen} ->
        text = Message.text(:join_reminder, screen.invited, game.game_id, screen.game_name)
        PubSub.msg(:spitegear, text)

      # A warning, not an error: errors are posted to the Slack alerts channel.
      {:error, reason} ->
        Logger.warning(
          "#{__MODULE__} could not read join screen for game #{game.game_id}: #{inspect(reason)}"
        )
    end
  end
end
