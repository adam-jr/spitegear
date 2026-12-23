defmodule SpitegearWeb.SlackController do
  use SpitegearWeb, :controller

  alias Spitegear.Games
  alias Spitegear.Slack.GameLink
  require Logger

  def handle_events(conn, %{"type" => "url_verification", "challenge" => challenge}) do
    json(conn, %{challenge: challenge})
  end

  def handle_events(conn, %{"type" => "event_callback", "event" => event}) do
    Logger.info("Received event: #{inspect(event)}")

    event["text"] |> GameLink.game_ids() |> Enum.each(&Games.track_new_game/1)

    send_resp(conn, 200, "ok")
  end

  def handle_events(conn, _params) do
    send_resp(conn, 400, "Bad Request")
  end
end
