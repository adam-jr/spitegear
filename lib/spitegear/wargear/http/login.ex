defmodule Spitegear.Wargear.HTTP.Login do
  @moduledoc false
  require Logger

  alias Spitegear.PubSub
  alias Spitegear.Settings
  alias Spitegear.Wargear.HTTP.Proxy

  @base_url "https://www.wargear.net"

  def refresh_cookie do
    username = System.fetch_env!("WARGEAR_USERNAME")
    password = System.fetch_env!("WARGEAR_PASSWORD")

    case login(username, password) do
      {:ok, cookie} ->
        Settings.put("wargear_cookie", cookie)
        Logger.info("#{__MODULE__} cookie refreshed successfully")

        PubSub.msg(
          :spitegear_alerts,
          ":white_check_mark: wargear.net cookie refreshed successfully"
        )

        :ok

      {:error, reason} ->
        Logger.error("#{__MODULE__} cookie refresh failed: #{inspect(reason)}")
        {:error, reason}
    end
  end

  def extract_cookie(headers) do
    headers
    |> Enum.filter(fn {name, _} -> String.downcase(name) == "set-cookie" end)
    |> Enum.flat_map(fn
      {_, values} when is_list(values) -> values
      {_, value} -> [value]
    end)
    |> Enum.map_join("; ", fn value ->
      value |> String.split(";") |> List.first() |> String.trim()
    end)
  end

  defp login(username, password) do
    body =
      URI.encode_query(%{
        "username" => username,
        "password" => password,
        "cookie_setting" => "autologin",
        "loginbtn" => "loginbtn",
        "uid" => ""
      })

    with {:ok, initial_cookies} <- get_initial_cookies(),
         headers = [
           {"Content-Type", "application/x-www-form-urlencoded"},
           {"Cookie", initial_cookies}
         ],
         post_opts =
           [body: body, headers: headers, redirect: false] ++ req_options(),
         {:ok, %{headers: resp_headers}} <-
           Req.post(@base_url <> "/player/login", post_opts),
         cookie when cookie != "" <- extract_cookie(resp_headers) do
      {:ok, cookie}
    else
      "" -> {:error, :no_cookie_in_response}
      {:error, reason} -> {:error, reason}
    end
  end

  defp req_options do
    Proxy.req_options() ++ Application.get_env(:spitegear, :login_req_options, [])
  end

  defp get_initial_cookies do
    opts = [receive_timeout: 15_000] ++ req_options()

    case Req.get(@base_url <> "/player/login", opts) do
      {:ok, %{headers: headers}} -> {:ok, extract_cookie(headers)}
      {:error, reason} -> {:error, reason}
    end
  end
end
