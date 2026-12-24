defmodule Spitegear.Worker.JoinReminderTest do
  use Spitegear.DataCase, async: false

  alias Spitegear.Games
  alias Spitegear.LiveGameState.Turns
  alias Spitegear.Wargear.HTTP.JoinScreen
  alias Spitegear.Worker.JoinReminder

  @game_id "81559140"
  @page File.read!("test/support/fixtures/join_screens/81559140.html")

  # 12:00 in Chicago (UTC-6 in January), well after the game was inserted.
  @noon ~U[2099-01-15 18:00:00Z]

  setup do
    Phoenix.PubSub.subscribe(Spitegear.PubSub, "slack_messages")
    {:ok, _} = Games.add_game(@game_id)
    stub_page(@page)
  end

  test "parses who has joined and who is awaited" do
    assert {:ok, screen} = JoinScreen.parse(@page)
    assert screen.game_name == "Super BestFriends Bowl CLXXIV"
    assert screen.invited == ["dandodd", "Kyjygyfyf"]

    assert screen.joined ==
             ["adam jormp jomp", "Hesh", "pants off vant hof", "Tallness", "ZachClash"]
  end

  test "mentions only the players who have not joined" do
    JoinReminder.send_due_reminders(@noon)

    assert_received {:message, :spitegear, text, nil}

    assert text ==
             "<@dan> <@json> still waiting on you to join " <>
               "<https://www.wargear.net/games/join/81559140|Super BestFriends Bowl CLXXIV>"
  end

  test "repeats every two hours, not sooner" do
    JoinReminder.send_due_reminders(@noon)
    assert_received {:message, _, _, _}

    JoinReminder.send_due_reminders(DateTime.add(@noon, 2 * 60 * 60 - 1))
    refute_received {:message, _, _, _}

    JoinReminder.send_due_reminders(DateTime.add(@noon, 2 * 60 * 60))
    assert_received {:message, _, _, _}
  end

  test "waits two hours after a game is first tracked" do
    JoinReminder.send_due_reminders(DateTime.utc_now())
    refute_received {:message, _, _, _}
  end

  test "stays quiet until 7am Chicago time" do
    JoinReminder.send_due_reminders(~U[2099-01-15 12:59:00Z])
    refute_received {:message, _, _, _}

    JoinReminder.send_due_reminders(~U[2099-01-15 13:00:00Z])
    assert_received {:message, _, _, _}
  end

  test "sends nothing once everyone has joined" do
    stub_page(String.replace(@page, "<td>Invited</td>", "<td>Joined</td>"))
    JoinReminder.send_due_reminders(@noon)
    refute_received {:message, _, _, _}
  end

  test "skips games that have started or finished" do
    {:ok, _} = Turns.start_turn(@game_id, "Hesh")
    Spitegear.Repo.insert!(%Spitegear.Game{game_id: "2", finished: "Wed Dec 23, 2026 11:30"})

    JoinReminder.send_due_reminders(@noon)
    refute_received {:message, _, _, _}
  end

  test "sends nothing when the page has no player table" do
    stub_page("<html><body>Attention Required!</body></html>")
    JoinReminder.send_due_reminders(@noon)
    refute_received {:message, _, _, _}
  end

  defp stub_page(page), do: Req.Test.stub(JoinScreen, &Req.Test.html(&1, page))
end
