defmodule Spitegear.Worker.SlackGamePollerTest do
  use ExUnit.Case, async: false

  alias Spitegear.Slack.API
  alias Spitegear.Worker.SlackGamePoller

  setup do
    previous = System.get_env("SLACK_AUTH_TOKEN")
    System.put_env("SLACK_AUTH_TOKEN", "test-token")

    on_exit(fn ->
      if previous,
        do: System.put_env("SLACK_AUTH_TOKEN", previous),
        else: System.delete_env("SLACK_AUTH_TOKEN")
    end)
  end

  test "tracks each game linked by a person, oldest first" do
    stub(%{
      ok: true,
      messages: [
        %{ts: "300.1", text: "good luck everyone"},
        %{ts: "200.1", text: join_link(2)},
        %{ts: "150.1", bot_id: "B1", text: join_link(99)},
        %{ts: "100.1", text: join_link(1)},
        %{ts: "50.1", subtype: "channel_join"}
      ]
    })

    assert :ok = SlackGamePoller.check_for_games(&send(self(), {:track, &1}))
    assert {:messages, [track: "1", track: "2"]} = Process.info(self(), :messages)
  end

  test "asks for the last two days of the spitegear channel" do
    test_pid = self()

    Req.Test.stub(API, fn conn ->
      send(test_pid, {:query, Plug.Conn.fetch_query_params(conn).query_params})
      Req.Test.json(conn, %{ok: true, messages: []})
    end)

    assert :ok = SlackGamePoller.check_for_games(fn _ -> flunk("nothing to track") end)
    assert_received {:query, %{"channel" => "C014W8DN81X", "oldest" => oldest}}
    assert_in_delta String.to_integer(oldest), System.os_time(:second) - 172_800, 5
  end

  test "returns Slack's error without tracking anything" do
    stub(%{ok: false, error: "missing_scope"})

    assert {:error, "missing_scope"} =
             SlackGamePoller.check_for_games(fn _ -> flunk("tracked") end)
  end

  defp stub(body), do: Req.Test.stub(API, &Req.Test.json(&1, body))

  defp join_link(id),
    do: "<https://www.wargear.net/games/join/#{id}|wargear.net/games/join/#{id}>"
end
