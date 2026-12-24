defmodule Spitegear.Worker.GamePoller do
  @moduledoc false
  use GenServer

  alias Spitegear.GameMaps
  alias Spitegear.Wargear.HTTP.History
  alias Spitegear.Wargear.HTTP.Proxy
  alias Spitegear.Wargear.HTTP.ViewScreen
  alias Spitegear.Worker.GameManager

  require Logger

  @interval :timer.seconds(60)
  @max_backoff :timer.hours(24)
  @night_recheck_interval :timer.minutes(30)
  @waking_hour 7
  @view_screen_interval :timer.minutes(1)
  @view_screen_max_polls 10

  # Applied to every delay before a wargear.net request, so many games
  # polling in parallel don't all hit it on the same fixed cadence.
  @jitter_fraction 0.15

  @state %{
    game_id: nil,
    total_fog: false,
    last_turn_id: nil,
    view_screen_timer: nil,
    view_screen_polls_remaining: 0,
    consecutive_failures: 0
  }

  def child_spec(opts) do
    game_id = Keyword.fetch!(opts, :game_id)
    total_fog = Keyword.get(opts, :total_fog, false)

    %{
      id: __MODULE__,
      start:
        {__MODULE__, :start_link,
         [[game_id: game_id, total_fog: total_fog, name: :"#{__MODULE__}_#{game_id}"]]},
      type: :worker,
      restart: :temporary
    }
  end

  def start_link(opts) do
    game_id = Keyword.fetch!(opts, :game_id)
    total_fog = Keyword.get(opts, :total_fog, false)
    name = Keyword.fetch!(opts, :name)

    GenServer.start_link(__MODULE__, [game_id: game_id, total_fog: total_fog], name: name)
  end

  @impl true
  def init(game_id: game_id, total_fog: total_fog) do
    Logger.info("Initializing #{__MODULE__} with game_id #{game_id} (total_fog: #{total_fog})")

    if total_fog do
      Logger.info(
        "#{__MODULE__} total fog mode: polling ViewScreen directly every #{@interval / 1000} second(s), skipping History"
      )
    else
      Logger.info("#{__MODULE__} will poll wargear.net every #{@interval / 1000} second(s)")
    end

    send(self(), :update_game)
    schedule_work()

    {:ok, %{@state | game_id: game_id, total_fog: total_fog}}
  end

  @impl true
  def handle_info(:work, state) do
    if night?() do
      Process.send_after(self(), :work, @night_recheck_interval)
      {:noreply, state}
    else
      do_work(state)
    end
  end

  def handle_info(:poll_view_screen, state) do
    case fetch_view_screen(state) do
      {:stop, state} -> {:stop, :normal, state}
      {:continue, state} -> {:noreply, state}
    end
  end

  def handle_info(:update_game, state) do
    case ViewScreen.get_game(state.game_id) do
      {:ok, view_screen} ->
        GameManager.notify_view_screen_fetched(state.game_id, view_screen)
        {:noreply, state}

      error ->
        Logger.error(
          "#{__MODULE__} initial ViewScreen.get_game failed for game #{state.game_id}: #{inspect(error)}"
        )

        {:noreply, state}
    end
  end

  def handle_info({:ssl_closed, _}, state), do: {:noreply, state}

  # Stray socket messages (e.g. leftover bytes from a failed proxy CONNECT)
  # can land in this mailbox after an HTTP call returns. Ignore them rather
  # than crash: the worker is `restart: :temporary` and would never come back.
  def handle_info(msg, state) do
    Logger.warning(
      "#{__MODULE__} ignoring unexpected message for game #{state.game_id}: #{inspect(msg, limit: 5, printable_limit: 200)}"
    )

    {:noreply, state}
  end

  def name(game_id), do: :"#{__MODULE__}_#{game_id}"

  @doc """
  Fetches the board image at `url` and stores it via `GameMaps.upsert/4`,
  retrying with backoff on failure.

  Runs entirely inside a detached `Task` — does not message any GenServer,
  so it completes even if the calling process (or this poller) has already
  stopped by the time the fetch finishes. Safe to call when a game just
  finished, when the `GamePoller` may terminate itself immediately after.
  """
  @spec fetch_board_image(String.t(), String.t(), integer() | nil) :: :ok
  def fetch_board_image(game_id, url, turn_id) do
    Task.start(fn -> do_fetch_board_image(url, turn_id, game_id, 0) end)
    :ok
  end

  defp do_work(%{total_fog: true, game_id: game_id} = state) do
    case ViewScreen.get_game(game_id) do
      {:ok, view_screen} ->
        GameManager.notify_view_screen_fetched(game_id, view_screen)
        state = %{state | consecutive_failures: 0}

        if Enum.any?(view_screen.winners) do
          {:stop, :normal, state}
        else
          schedule_work()
          {:noreply, state}
        end

      error ->
        handle_total_fog_failure(error, state)
    end
  end

  defp do_work(%{game_id: game_id, last_turn_id: nil} = state) do
    case History.latest_turn(game_id) do
      {:ok, %{"turnid" => turn_id} = turn_data} ->
        GameManager.notify_history_fetched(game_id, turn_data)
        schedule_work()
        {:noreply, %{state | last_turn_id: turn_id, consecutive_failures: 0}}

      error ->
        handle_history_failure(error, state)
    end
  end

  defp do_work(%{game_id: game_id, last_turn_id: last_turn_id} = state) do
    case History.latest_turn(game_id) do
      {:ok, %{"turnid" => ^last_turn_id} = turn_data} ->
        GameManager.notify_history_fetched(game_id, turn_data)
        schedule_work()
        {:noreply, %{state | consecutive_failures: 0}}

      {:ok, %{"turnid" => turn_id} = turn_data} ->
        GameManager.notify_history_fetched(game_id, turn_data)
        if state.view_screen_timer, do: Process.cancel_timer(state.view_screen_timer)

        state = %{
          state
          | last_turn_id: turn_id,
            view_screen_timer: nil,
            view_screen_polls_remaining: @view_screen_max_polls,
            consecutive_failures: 0
        }

        case fetch_view_screen(state) do
          {:stop, state} ->
            {:stop, :normal, state}

          {:continue, state} ->
            schedule_work()
            {:noreply, state}
        end

      error ->
        handle_history_failure(error, state)
    end
  end

  @doc "Returns `true` during quiet hours (before 07:00 America/Chicago)."
  @spec night?(DateTime.t()) :: boolean()
  def night?(now \\ DateTime.utc_now()) do
    case DateTime.shift_zone(now, "America/Chicago") do
      {:ok, chicago} -> chicago.hour < @waking_hour
      _ -> false
    end
  end

  defp fetch_view_screen(state) do
    polls_remaining = state.view_screen_polls_remaining - 1

    case ViewScreen.get_game(state.game_id) do
      {:ok, view_screen} ->
        GameManager.notify_view_screen_fetched(state.game_id, view_screen)
        state = %{state | view_screen_polls_remaining: polls_remaining}

        if Enum.any?(view_screen.winners) do
          {:stop, state}
        else
          {timer, remaining} = maybe_schedule_view_screen_poll(polls_remaining)
          {:continue, %{state | view_screen_timer: timer, view_screen_polls_remaining: remaining}}
        end

      error ->
        Logger.error(
          "#{__MODULE__} ViewScreen.get_game failed for game #{state.game_id}: #{inspect(error)}"
        )

        {timer, remaining} = maybe_schedule_view_screen_poll(polls_remaining)
        {:continue, %{state | view_screen_timer: timer, view_screen_polls_remaining: remaining}}
    end
  end

  defp maybe_schedule_view_screen_poll(remaining) when remaining > 0 do
    {Process.send_after(self(), :poll_view_screen, jitter(@view_screen_interval)), remaining}
  end

  defp maybe_schedule_view_screen_poll(_), do: {nil, 0}

  defp handle_total_fog_failure(error, state) do
    failures = state.consecutive_failures + 1

    Logger.error(
      "#{__MODULE__} total fog ViewScreen.get_game failed for game #{state.game_id} (#{failures} consecutive failure(s)): #{inspect(error)}"
    )

    schedule_work(failures)
    {:noreply, %{state | consecutive_failures: failures}}
  end

  defp handle_history_failure(error, state) do
    failures = state.consecutive_failures + 1

    Logger.error(
      "#{__MODULE__} History.latest_turn failed for game #{state.game_id} (#{failures} consecutive failure(s)): #{inspect(error)}"
    )

    schedule_work(failures)
    {:noreply, %{state | consecutive_failures: failures}}
  end

  defp schedule_work(failures \\ 0)
  defp schedule_work(0), do: Process.send_after(self(), :work, jitter(@interval))

  defp schedule_work(failures) do
    delay = min(@interval * Integer.pow(2, min(failures, 20)), @max_backoff)
    Process.send_after(self(), :work, jitter(delay))
  end

  @doc false
  @spec jitter(pos_integer()) :: pos_integer()
  def jitter(ms) do
    spread = trunc(ms * @jitter_fraction)
    ms + Enum.random(-spread..spread)
  end

  @backoff_ms [5_000, 15_000, 30_000]
  @max_attempts length(@backoff_ms) + 1

  defp do_fetch_board_image(url, turn_id, game_id, attempt) do
    opts = [receive_timeout: 60_000, decode_body: false] ++ Proxy.req_options()

    case Req.get(url, opts) do
      {:ok, %{status: 200, body: body, headers: headers}} ->
        GameMaps.upsert(game_id, turn_id, body, board_image_content_type(headers))

      _ when attempt + 1 < @max_attempts ->
        Process.sleep(Enum.at(@backoff_ms, attempt))
        do_fetch_board_image(url, turn_id, game_id, attempt + 1)

      _ ->
        Logger.warning("#{__MODULE__} board image fetch failed for game #{game_id}")
    end
  end

  defp board_image_content_type(headers) do
    headers
    |> Map.get("content-type", ["image/png"])
    |> List.first()
    |> String.split(";")
    |> List.first()
    |> String.trim()
  end
end
