defmodule Spitegear.Wargear.HTTP.Page do
  @moduledoc """
  Fetches the raw HTML of a logged-in wargear.net game page. Nothing is stored.
  """

  require Logger

  alias Spitegear.Settings
  alias Spitegear.Wargear.HTTP.Login
  alias Spitegear.Wargear.HTTP.LogSnapshot
  alias Spitegear.Wargear.HTTP.Proxy

  @host "www.wargear.net"
  @max_redirects 3

  @doc "Builds the wargear.net URL for an allowed path, or `:error`."
  @spec url(term()) :: {:ok, String.t()} | :error
  def url("/games/view/" <> id), do: build(id, &"https://#{@host}/games/view/#{&1}")
  def url("/games/log/" <> id), do: build(id, &LogSnapshot.url/1)
  def url(_path), do: :error

  @doc "Fetches a URL from `url/1`, refreshing an expired session once."
  @spec get(String.t()) :: {:ok, binary()} | {:error, term()}
  def get(url) do
    with :session_expired <- fetch(url, @max_redirects),
         :ok <- Login.refresh_cookie(),
         :session_expired <- fetch(url, @max_redirects) do
      {:error, :session_expired}
    end
  end

  defp build(id, to_url) do
    if id =~ ~r/\A[0-9]+\z/, do: {:ok, to_url.(id)}, else: :error
  end

  # Redirects are followed here rather than by Req, so the cookie never leaves
  # wargear.net.
  defp fetch(url, redirects_left) do
    opts =
      [
        headers: [{"Cookie", Settings.get("wargear_cookie") || ""}],
        receive_timeout: 30_000,
        decode_body: false,
        redirect: false,
        retry: false
      ] ++ Proxy.req_options() ++ Application.get_env(:spitegear, :agent_page_req_options, [])

    case Req.get(url, opts) do
      {:ok, %{status: 200, body: body}} ->
        if login_required?(body), do: :session_expired, else: {:ok, body}

      {:ok, %{status: status} = response} when status in [301, 302, 303, 307, 308] ->
        follow(url, Req.Response.get_header(response, "location"), redirects_left)

      {:ok, %{status: status}} ->
        {:error, {:http, status}}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp follow(url, [location], redirects_left) do
    target = URI.merge(url, location)

    cond do
      login_required?(location) ->
        :session_expired

      redirects_left == 0 ->
        {:error, :too_many_redirects}

      match?(%URI{scheme: "https", host: @host, port: 443, userinfo: nil}, target) ->
        fetch(URI.to_string(target), redirects_left - 1)

      true ->
        {:error, :redirect_off_site}
    end
  end

  defp follow(_url, _location, _redirects_left), do: {:error, :bad_redirect}

  defp login_required?(text), do: String.contains?(text, "login_required=1")
end
