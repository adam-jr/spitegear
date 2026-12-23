defmodule Spitegear.Worker.GameManager do
  @moduledoc """
  Manages game state for a single active game.

  One `GameManager` GenServer runs per active game. Rather than polling
  wargear.net directly, it receives notifications from `GamePoller` whenever
  that poller successfully fetches a `History.latest_turn` or `ViewScreen`.

  Start and stop a manager for any running game from the admin:

      Games.start_game_manager(game_id)
      Games.stop_game_manager(game_id)
  """

  use GenServer

  alias Spitegear.GameLog.Processor
  alias Spitegear.Games
  alias Spitegear.LiveGameState

  require Logger

  def child_spec(game_id: game_id) do
    %{
      id: {__MODULE__, game_id},
      start: {__MODULE__, :start_link, [[game_id: game_id, name: name(game_id)]]},
      type: :worker,
      restart: :temporary
    }
  end

  def start_link(game_id: game_id, name: name) do
    GenServer.start_link(__MODULE__, [game_id: game_id], name: name)
  end

  @doc "Returns the registered process name for `game_id`."
  @spec name(String.t()) :: atom()
  def name(game_id), do: :"#{__MODULE__}_#{game_id}"

  @doc "Returns `true` if a `GameManager` is currently running for `game_id`."
  @spec alive?(String.t()) :: boolean()
  def alive?(game_id), do: Process.whereis(name(game_id)) != nil

  @doc "Stops the running `GameManager` for `game_id`. No-op if none is running."
  @spec stop(String.t()) :: :ok
  def stop(game_id) do
    case Process.whereis(name(game_id)) do
      nil -> :ok
      pid -> GenServer.stop(pid, :normal)
    end
  end

  @doc "Notifies the manager of a successful `History.latest_turn` fetch. No-op if not running."
  @spec notify_history_fetched(String.t(), map()) :: :ok
  def notify_history_fetched(game_id, turn_data) do
    if alive?(game_id), do: GenServer.cast(name(game_id), {:history_fetched, turn_data})
    :ok
  end

  @doc "Notifies the manager of a successful `ViewScreen.get_game` fetch. No-op if not running."
  @spec notify_view_screen_fetched(String.t(), term()) :: :ok
  def notify_view_screen_fetched(game_id, view_screen) do
    if alive?(game_id), do: GenServer.cast(name(game_id), {:view_screen_fetched, view_screen})
    :ok
  end

  @impl true
  def init(game_id: game_id) do
    Logger.info("#{__MODULE__} starting for game #{game_id}")
    {:ok, %{game_state: %LiveGameState{game_id: game_id}}, {:continue, :hydrate}}
  end

  @impl true
  def handle_continue(:hydrate, %{game_state: game_state} = state) do
    {:noreply, %{state | game_state: LiveGameState.hydrate(game_state)}}
  end

  @impl true
  def handle_cast({:history_fetched, turn_data}, %{game_state: game_state} = state) do
    game_state =
      game_state
      |> LiveGameState.record_changed_history_response(turn_data)
      |> LiveGameState.send_reminder()
      |> LiveGameState.announce_moving()

    {:noreply, %{state | game_state: game_state}}
  end

  def handle_cast({:view_screen_fetched, view_screen}, %{game_state: game_state} = state) do
    Games.upsert_game(view_screen)

    game_state =
      game_state
      |> LiveGameState.record_changed_view_screen_db(view_screen)
      |> LiveGameState.advance_turn()
      |> LiveGameState.fetch_board_image_if_advanced()
      |> LiveGameState.fetch_log_if_unfogged()
      |> LiveGameState.infer_deaths_from_skip()
      |> LiveGameState.detect_eliminations()
      |> LiveGameState.announce_next_round()
      |> LiveGameState.announce_next_turn()
      |> LiveGameState.send_reminder_if_total_fog()
      |> LiveGameState.announce_winners()
      |> LiveGameState.fetch_board_image_if_finished()

    {:noreply, %{state | game_state: game_state}}
  end

  def handle_cast(:finish_game, %{game_state: %{game_id: game_id}} = state) do
    Logger.info("#{__MODULE__} game #{game_id} finished — fetching final log")
    fetch_log_async(game_id)
    {:stop, :normal, state}
  end

  def handle_cast(:fetch_log, %{game_state: %{game_id: game_id}} = state) do
    Logger.info("#{__MODULE__} fetching log for game #{game_id} after turn advance")
    fetch_log_async(game_id)
    {:noreply, state}
  end

  @impl true
  def handle_info({:ssl_closed, _}, state), do: {:noreply, state}

  # Stray socket messages (e.g. leftover bytes from a failed proxy CONNECT)
  # can land in this mailbox after an HTTP call returns. Ignore them rather
  # than crash: the worker is `restart: :temporary` and would never come back.
  def handle_info(msg, state) do
    Logger.warning(
      "#{__MODULE__} ignoring unexpected message for game #{state.game_state.game_id}: #{inspect(msg, limit: 5, printable_limit: 200)}"
    )

    {:noreply, state}
  end

  # Runs in a detached task so it completes even when this process stops
  # right after dispatching it, as it does on `:finish_game`.
  defp fetch_log_async(game_id) do
    Task.start(fn ->
      case Processor.refetch_and_process(game_id) do
        {:ok, counts} ->
          Logger.info("#{__MODULE__} log fetch complete for game #{game_id}: #{inspect(counts)}")

        {:error, reason} ->
          Logger.error("#{__MODULE__} log fetch failed for game #{game_id}: #{inspect(reason)}")
      end
    end)
  end
end
