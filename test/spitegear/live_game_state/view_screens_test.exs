defmodule Spitegear.LiveGameState.ViewScreensTest do
  use Spitegear.DataCase, async: true

  alias Spitegear.LiveGameState.ViewScreen
  alias Spitegear.LiveGameState.ViewScreens
  alias Spitegear.LiveGameState.WargearViewScreenDb
  alias Spitegear.Repo
  alias Spitegear.Wargear.HTTP.ViewScreen, as: RawViewScreen

  defp player(name), do: %{name: name, slack_name: "@#{name}", color: nil}

  defp build_raw(attrs \\ []) do
    %RawViewScreen{
      game_id: Keyword.get(attrs, :game_id, "11111"),
      game_name: "Test Game",
      board_name: "Classic",
      created: "2024-01-01",
      finished: Keyword.get(attrs, :finished, nil),
      current_player: Keyword.get(attrs, :current_player, player("adam")),
      players: Keyword.get(attrs, :players, [player("adam"), player("bob")]),
      eliminated: Keyword.get(attrs, :eliminated, []),
      winners: Keyword.get(attrs, :winners, []),
      fogged?: Keyword.get(attrs, :fogged?, false)
    }
  end

  defp insert_snapshot(attrs \\ []) do
    Repo.insert!(%WargearViewScreenDb{
      game_id: Keyword.get(attrs, :game_id, "11111"),
      current_player_name: Keyword.get(attrs, :current_player_name, "adam"),
      players: [],
      eliminated: [],
      winners: [],
      fogged: false
    })
  end

  describe "get_latest/1" do
    test "returns nil when no snapshots exist" do
      assert ViewScreens.get_latest("11111") == nil
    end

    test "returns the most recently inserted snapshot" do
      Repo.insert!(%WargearViewScreenDb{
        game_id: "11111",
        current_player_name: "adam",
        players: [],
        eliminated: [],
        winners: [],
        fogged: false,
        inserted_at: ~U[2024-01-01 00:00:00Z],
        updated_at: ~U[2024-01-01 00:00:00Z]
      })

      Repo.insert!(%WargearViewScreenDb{
        game_id: "11111",
        current_player_name: "bob",
        players: [],
        eliminated: [],
        winners: [],
        fogged: false,
        inserted_at: ~U[2024-01-02 00:00:00Z],
        updated_at: ~U[2024-01-02 00:00:00Z]
      })

      assert ViewScreens.get_latest("11111").current_player_name == "bob"
    end

    test "does not return snapshots from other games" do
      insert_snapshot(game_id: "99999")
      assert ViewScreens.get_latest("11111") == nil
    end
  end

  describe "get_prev/1" do
    test "returns nil when no snapshots exist" do
      assert ViewScreens.get_prev("11111") == nil
    end

    test "returns nil when only one snapshot exists" do
      insert_snapshot()
      assert ViewScreens.get_prev("11111") == nil
    end

    test "returns the second most recent snapshot" do
      Repo.insert!(%WargearViewScreenDb{
        game_id: "11111",
        current_player_name: "adam",
        players: [],
        eliminated: [],
        winners: [],
        fogged: false,
        inserted_at: ~U[2024-01-01 00:00:00Z],
        updated_at: ~U[2024-01-01 00:00:00Z]
      })

      Repo.insert!(%WargearViewScreenDb{
        game_id: "11111",
        current_player_name: "bob",
        players: [],
        eliminated: [],
        winners: [],
        fogged: false,
        inserted_at: ~U[2024-01-02 00:00:00Z],
        updated_at: ~U[2024-01-02 00:00:00Z]
      })

      assert ViewScreens.get_prev("11111").current_player_name == "adam"
    end
  end

  describe "record_if_changed/1" do
    test "inserts a snapshot when none exists yet" do
      assert {:ok, %ViewScreen{}} = ViewScreens.record_if_changed(build_raw())
      assert Repo.aggregate(WargearViewScreenDb, :count) == 1
    end

    test "inserts a new snapshot when current player changes" do
      ViewScreens.record_if_changed(build_raw(current_player: player("adam")))

      assert {:ok, %ViewScreen{}} =
               ViewScreens.record_if_changed(build_raw(current_player: player("bob")))

      assert Repo.aggregate(WargearViewScreenDb, :count) == 2
    end

    test "returns :unchanged when nothing has changed" do
      raw = build_raw()
      ViewScreens.record_if_changed(raw)
      assert {:ok, :unchanged} = ViewScreens.record_if_changed(raw)
      assert Repo.aggregate(WargearViewScreenDb, :count) == 1
    end

    test "inserts when a player is newly eliminated" do
      ViewScreens.record_if_changed(build_raw(eliminated: []))

      assert {:ok, %ViewScreen{}} =
               ViewScreens.record_if_changed(build_raw(eliminated: [player("bob")]))

      assert Repo.aggregate(WargearViewScreenDb, :count) == 2
    end

    test "inserts when winners are set" do
      ViewScreens.record_if_changed(build_raw(winners: []))

      assert {:ok, %ViewScreen{}} =
               ViewScreens.record_if_changed(build_raw(winners: [player("adam")]))

      assert Repo.aggregate(WargearViewScreenDb, :count) == 2
    end

    test "inserts when game is finished" do
      ViewScreens.record_if_changed(build_raw(finished: nil))

      assert {:ok, %ViewScreen{}} =
               ViewScreens.record_if_changed(build_raw(finished: "2024-12-01"))

      assert Repo.aggregate(WargearViewScreenDb, :count) == 2
    end

    test "inserts when fogged state changes" do
      ViewScreens.record_if_changed(build_raw(fogged?: false))

      assert {:ok, %ViewScreen{}} =
               ViewScreens.record_if_changed(build_raw(fogged?: true))

      assert Repo.aggregate(WargearViewScreenDb, :count) == 2
    end

    test "stores player name, slack_name, and color in players list" do
      ViewScreens.record_if_changed(build_raw())
      [snapshot] = Repo.all(WargearViewScreenDb)

      assert snapshot.players == [
               %{"name" => "adam", "slack_name" => "@adam", "color" => nil},
               %{"name" => "bob", "slack_name" => "@bob", "color" => nil}
             ]
    end
  end

  describe "prune/1" do
    test "deletes old snapshots but keeps the latest one of each game" do
      days_ago = fn days ->
        DateTime.utc_now() |> DateTime.add(-days * 86_400) |> DateTime.truncate(:second)
      end

      insert = fn game_id, player_name, days ->
        Repo.insert!(%WargearViewScreenDb{
          game_id: game_id,
          current_player_name: player_name,
          players: [],
          eliminated: [],
          winners: [],
          fogged: false,
          inserted_at: days_ago.(days),
          updated_at: days_ago.(days)
        })
      end

      # A game with only old snapshots, and one with a recent snapshot too.
      insert.("11111", "adam", 200)
      insert.("11111", "bob", 100)
      insert.("22222", "carl", 100)
      insert.("22222", "dana", 1)

      {count, _} = ViewScreens.prune(90)
      assert count == 2

      remaining = Repo.all(WargearViewScreenDb) |> Enum.map(& &1.current_player_name)
      assert Enum.sort(remaining) == ["bob", "dana"]
    end

    test "leaves recent snapshots untouched" do
      insert_snapshot()
      {count, _} = ViewScreens.prune(90)
      assert count == 0
      assert Repo.aggregate(WargearViewScreenDb, :count) == 1
    end
  end
end
