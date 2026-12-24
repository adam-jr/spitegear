defmodule SpitegearWeb.WebhookBodyLimitTest do
  @moduledoc """
  The Slack and Sleeper webhooks rely on Plug's default JSON body limit (1 MB
  since Plug 1.21).
  """

  use SpitegearWeb.ConnCase, async: true

  defp post_json(conn, path, payload) do
    conn
    |> put_req_header("content-type", "application/json")
    |> post(path, Jason.encode!(payload))
  end

  # Far more than either service sends, and still under the limit.
  defp large_text, do: String.duplicate("a", 500_000)

  defp oversized_text, do: String.duplicate("a", 1_000_001)

  defp slack_event(text), do: %{type: "event_callback", event: %{type: "message", text: text}}

  test "Slack events under the limit are accepted", %{conn: conn} do
    conn = post_json(conn, ~p"/api/slack/events", slack_event(large_text()))

    assert response(conn, 200) == "ok"
  end

  test "Sleeper draft picks under the limit are accepted", %{conn: conn} do
    conn = post_json(conn, ~p"/api/sleeper/draftpick", %{metadata: large_text()})

    assert json_response(conn, 200) == "ok"
  end

  test "webhook bodies over the limit are refused", %{conn: conn} do
    for {path, payload} <- [
          {~p"/api/slack/events", slack_event(oversized_text())},
          {~p"/api/sleeper/draftpick", %{metadata: oversized_text()}}
        ] do
      assert_error_sent 413, fn -> post_json(conn, path, payload) end
    end
  end
end
