defmodule Spitegear.GamesTest do
  # Not async: `track_new_game` broadcasts on the shared "slack_messages" topic,
  # which other async tests subscribe to.
  use Spitegear.DataCase, async: false

  alias Spitegear.Game
  alias Spitegear.Games
  alias Spitegear.Repo
  alias Spitegear.TurnHistory
  alias Spitegear.Wargear.HTTP.ViewScreen

  defp build_view_screen(attrs \\ []) do
    game_id = Keyword.get(attrs, :game_id, "11111")

    %ViewScreen{
      game_id: game_id,
      url: URI.parse("https://www.wargear.net/games/view/#{game_id}"),
      game_name: Keyword.get(attrs, :game_name, "Test Game"),
      board_name: Keyword.get(attrs, :board_name, "Classic"),
      created: Keyword.get(attrs, :created, "2024-01-01"),
      finished: Keyword.get(attrs, :finished, nil),
      winners: Keyword.get(attrs, :winners, [])
    }
  end

  describe "track_new_game/2" do
    test "adds and starts a game the first time only" do
      test_pid = self()
      start = &send(test_pid, {:started, &1})

      assert :started = Games.track_new_game("81559140", start)
      assert %Game{} = Games.get_game("81559140")
      assert_received {:started, "81559140"}

      assert :already_tracked = Games.track_new_game("81559140", start)
      refute_received {:started, _}
    end

    test "does not restart a finished game" do
      {:ok, _} = Games.upsert_game(build_view_screen(game_id: "5", finished: "2024-06-01"))

      assert :already_tracked = Games.track_new_game("5", fn _ -> flunk("restarted") end)
    end
  end

  describe "list_active_games/0" do
    test "returns only games with nil finished" do
      {:ok, _} = Games.upsert_game(build_view_screen(game_id: "1"))
      {:ok, _} = Games.upsert_game(build_view_screen(game_id: "2", finished: "2024-06-01"))

      active = Games.list_active_games()
      assert length(active) == 1
      assert hd(active).game_id == "1"
    end

    test "returns empty list when no active games" do
      {:ok, _} = Games.upsert_game(build_view_screen(finished: "2024-06-01"))
      assert Games.list_active_games() == []
    end
  end

  describe "set_total_fog/2" do
    test "persists the flag on the game row" do
      {:ok, _} = Games.upsert_game(build_view_screen(game_id: "3"))

      assert :ok = Games.set_total_fog("3", true)
      assert Games.get_game("3").total_fog == true

      assert :ok = Games.set_total_fog("3", false)
      assert Games.get_game("3").total_fog == false
    end

    test "is a no-op for a game that doesn't exist" do
      assert :ok = Games.set_total_fog("does-not-exist", true)
    end
  end

  describe "upsert_game/1" do
    test "inserts a new game row" do
      assert {:ok, game} = Games.upsert_game(build_view_screen())
      assert game.game_id == "11111"
      assert game.game_name == "Test Game"
      assert game.finished == nil
    end

    test "updates existing row on conflicting game_id" do
      Games.upsert_game(build_view_screen())
      {:ok, _} = Games.upsert_game(build_view_screen(game_name: "Renamed"))
      assert Repo.aggregate(Game, :count) == 1
      assert Repo.get_by(Game, game_id: "11111").game_name == "Renamed"
    end

    test "stores winner names as array" do
      winner = %{name: "pants off vant hof", slack_name: "@cvanthof85"}
      {:ok, game} = Games.upsert_game(build_view_screen(winners: [winner]))
      assert game.winners == ["pants off vant hof"]
    end

    test "marks game as finished" do
      {:ok, game} = Games.upsert_game(build_view_screen(finished: "2024-12-01"))
      assert game.finished == "2024-12-01"
    end
  end

  describe "completed_rounds/1" do
    test "returns 0 with no turn history" do
      assert Games.completed_rounds("11111") == 0
    end

    test "counts complete rounds from turn sequence" do
      insert_turn_sequence("11111", ~w[adam bob adam bob adam])
      assert Games.completed_rounds("11111") == 2
    end

    test "returns 5 at the five-round boundary (triggers stats post)" do
      insert_turn_sequence("11111", ~w[adam bob adam bob adam bob adam bob adam bob])
      completed = Games.completed_rounds("11111")
      assert completed == 5
      assert rem(completed, 5) == 0
    end

    test "does not count a partial round as complete" do
      insert_turn_sequence("11111", ~w[adam bob adam bob adam bob adam bob adam])
      assert Games.completed_rounds("11111") == 4
    end

    test "infers eliminated player from turn sequence gaps" do
      # bob eliminated after round 2; adam continues alone for rounds 3-5
      insert_turn_sequence("11111", ~w[adam bob adam bob adam adam adam])
      assert Games.completed_rounds("11111") == 5
    end

    test "increments when the last player in a round finishes — triggers round announcement" do
      base = ~U[2024-01-01 00:00:00Z]

      Repo.insert!(%TurnHistory{
        game_id: "11111",
        player_name: "adam",
        started: base,
        ended: DateTime.add(base, 599)
      })

      Repo.insert!(%TurnHistory{
        game_id: "11111",
        player_name: "bob",
        started: DateTime.add(base, 600),
        ended: DateTime.add(base, 1199)
      })

      # [adam, bob] — no repeat yet, round 1 not counted
      assert Games.completed_rounds("11111") == 0

      Repo.insert!(%TurnHistory{
        game_id: "11111",
        player_name: "adam",
        started: DateTime.add(base, 1200),
        ended: DateTime.add(base, 1799)
      })

      # [adam, bob, adam] — adam repeated, round 1 is now complete
      assert Games.completed_rounds("11111") == 1
    end
  end

  describe "turn_stats/1" do
    test "returns avg, fastest, and slowest durations per player" do
      now = DateTime.utc_now() |> DateTime.truncate(:second)
      insert_turns_with_durations("11111", "adam", now, [60, 120, 180])

      stats = Games.turn_stats("11111")
      assert length(stats) == 1

      [s] = stats
      assert s.player_name == "adam"
      assert s.count == 3
      assert s.avg_seconds == 120
      assert s.fastest_seconds == 60
      assert s.slowest_seconds == 180
    end

    test "returns stats for multiple players sorted by name" do
      now = DateTime.utc_now() |> DateTime.truncate(:second)
      insert_turns_with_durations("11111", "zara", now, [100])
      insert_turns_with_durations("11111", "adam", now, [200])

      stats = Games.turn_stats("11111")
      assert Enum.map(stats, & &1.player_name) == ["adam", "zara"]
    end
  end

  defp insert_turn_sequence(game_id, players) do
    base = ~U[2024-01-01 00:00:00Z]

    Enum.with_index(players, fn player, i ->
      started = DateTime.add(base, i * 600)
      ended = DateTime.add(base, i * 600 + 599)

      Repo.insert!(%TurnHistory{
        game_id: game_id,
        player_name: player,
        started: started,
        ended: ended
      })
    end)
  end

  defp insert_turns_with_durations(game_id, player_name, base_time, durations) do
    Enum.reduce(durations, base_time, fn duration, offset ->
      started = offset
      ended = DateTime.add(offset, duration)

      Repo.insert!(%TurnHistory{
        game_id: game_id,
        player_name: player_name,
        started: started,
        ended: ended
      })

      DateTime.add(ended, 60)
    end)
  end
end
