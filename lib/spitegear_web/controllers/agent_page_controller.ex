defmodule SpitegearWeb.AgentPageController do
  @moduledoc """
  Lets Taskman agents read logged-in wargear.net pages without ever seeing
  spitegear's credentials. The app is public, so the bearer token is the only
  protection.
  """

  use SpitegearWeb, :controller

  require Logger

  alias Spitegear.Wargear.HTTP.Page
  alias Spitegear.Wargear.HTTP.RateLimit

  plug :require_token

  def show(conn, _params) do
    with %{"path" => path} = query when map_size(query) == 1 <- conn.query_params,
         {:ok, url} <- Page.url(path) do
      fetch(conn, url)
    else
      _ -> error(conn, 400, "path not allowed")
    end
  end

  defp fetch(conn, url) do
    if RateLimit.allow?() do
      case Page.get(url) do
        {:ok, html} ->
          conn
          |> put_resp_content_type("text/html")
          |> send_resp(200, html)

        {:error, reason} ->
          Logger.warning("#{__MODULE__} failed to fetch #{url}: #{inspect(reason)}")
          error(conn, 502, "wargear request failed")
      end
    else
      error(conn, 429, "rate limit exceeded")
    end
  end

  defp require_token(conn, _opts) do
    token = Application.get_env(:spitegear, :agent_fetch_token)

    with true <- is_binary(token) and String.trim(token) != "",
         ["Bearer " <> given] <- get_req_header(conn, "authorization"),
         true <- Plug.Crypto.secure_compare(given, token) do
      conn
    else
      _ -> conn |> error(401, "unauthorized") |> halt()
    end
  end

  defp error(conn, status, message) do
    conn |> put_status(status) |> json(%{error: message})
  end
end
