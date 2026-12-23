defmodule Spitegear.Worker.GameManagerTest do
  use Spitegear.DataCase

  import ExUnit.CaptureLog

  alias Spitegear.GameLog.Processor
  alias Spitegear.GameLogSnapshot
  alias Spitegear.LiveGameState
  alias Spitegear.Repo
  alias Spitegear.Wargear.HTTP.LogSnapshot
  alias Spitegear.Worker.GameManager

  @game_id "81556597"

  describe "handle_cast(:finish_game)" do
    test "processes the log into events for a game that was fogged until it finished" do
      stub_log(["Hesh started turn", "Hesh ended turn", "Game won by Hesh"])

      finish_game()

      assert ["Hesh started turn", "Hesh ended turn", "Game won by Hesh"] = raw_actions()
    end

    test "adds the final turn when an earlier snapshot was already processed" do
      stub_log(["Hesh started turn"])
      {:ok, %{new_events: 1}} = Processor.refetch_and_process(@game_id)

      stub_log(["Hesh started turn", "Game won by Hesh"])
      finish_game()

      assert ["Hesh started turn", "Game won by Hesh"] = raw_actions()
      assert Repo.one!(GameLogSnapshot).html =~ "Game won by Hesh"
    end
  end

  describe "handle_info/2 with unexpected messages" do
    test "ignores a stray :tcp message instead of crashing" do
      state = %{game_state: %LiveGameState{game_id: @game_id}}
      msg = {:tcp, :fake_port, "<html>500 Internal Privoxy Error</html>"}

      log =
        capture_log(fn -> assert {:noreply, ^state} = GameManager.handle_info(msg, state) end)

      assert log =~ "ignoring unexpected message for game #{@game_id}"
    end
  end

  defp finish_game do
    state = %{game_state: %LiveGameState{game_id: @game_id}}
    # Drop notifications from any earlier fetch so we wait on the right process.
    flush_fetches()

    assert {:stop, :normal, ^state} = GameManager.handle_cast(:finish_game, state)

    assert_receive {:log_fetched_by, pid}, 1_000
    ref = Process.monitor(pid)
    assert_receive {:DOWN, ^ref, :process, ^pid, _}, 5_000
  end

  defp flush_fetches do
    receive do
      {:log_fetched_by, _} -> flush_fetches()
    after
      0 -> :ok
    end
  end

  defp raw_actions, do: @game_id |> Processor.list_events() |> Enum.map(& &1.raw_action)

  defp stub_log(actions) do
    test_pid = self()

    Req.Test.stub(LogSnapshot, fn conn ->
      send(test_pid, {:log_fetched_by, self()})
      Req.Test.html(conn, log_html(actions))
    end)
  end

  defp log_html(actions) do
    rows =
      actions
      |> Enum.with_index(1)
      |> Enum.map_join(fn {action, seq} ->
        cells = [seq, "Dec 15, 2026 21:29", 1, action, "", "", "", "", "", 1]
        "<TR>" <> Enum.map_join(cells, &"<TD>#{&1}</TD>") <> "</TR>"
      end)

    "<HTML><BODY><TABLE class='data'><TR><TH>ID</TH></TR>#{rows}</TABLE></BODY></HTML>"
  end
end
