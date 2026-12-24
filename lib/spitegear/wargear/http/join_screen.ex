defmodule Spitegear.Wargear.HTTP.JoinScreen do
  @moduledoc """
  Fetches and parses a game's join screen (`/games/join/:id`), which lists each
  seat's player as `Joined` or `Invited`.
  """

  alias Spitegear.Settings
  alias Spitegear.Wargear.HTTP.Login
  alias Spitegear.Wargear.HTTP.Proxy

  @type t :: %__MODULE__{game_name: String.t(), invited: [String.t()], joined: [String.t()]}

  defstruct game_name: nil, invited: [], joined: []

  @doc "Fetches the join screen, refreshing an expired session once."
  @spec get(String.t()) :: {:ok, t()} | {:error, term()}
  def get(game_id), do: fetch(game_id, false)

  @doc "Parses join screen HTML. Fails if the page has no player status table."
  @spec parse(String.t()) :: {:ok, t()} | {:error, :no_player_table}
  def parse(body) do
    with {:ok, document} <- Floki.parse_document(body),
         [_ | _] = players <- document |> Floki.find("table.data") |> Enum.flat_map(&players/1) do
      {:ok,
       %__MODULE__{
         game_name: game_name(document),
         invited: for({name, "Invited"} <- players, do: name),
         joined: for({name, "Joined"} <- players, do: name)
       }}
    else
      _ -> {:error, :no_player_table}
    end
  end

  # Returns `{name, status}` per seat, locating both columns by their headers.
  defp players(table) do
    headers = table |> Floki.find("th") |> Enum.map(&cell_text/1)
    name_index = Enum.find_index(headers, &(&1 == "Player"))
    status_index = Enum.find_index(headers, &(&1 == "Status"))

    if name_index && status_index do
      table |> Floki.find("tr") |> Enum.flat_map(&seat(&1, name_index, status_index))
    else
      []
    end
  end

  defp seat(row, name_index, status_index) do
    cells = Floki.find(row, "td")
    link = cells |> Enum.slice(name_index, 1) |> Floki.find("a")
    status = Enum.at(cells, status_index)

    if link != [] and status, do: [{cell_text(link), cell_text(status)}], else: []
  end

  defp game_name(document) do
    document |> Floki.find("h1") |> cell_text() |> String.replace_prefix("Game: ", "")
  end

  defp cell_text(node), do: node |> List.wrap() |> Floki.text() |> String.trim()

  defp fetch(game_id, retried?) do
    opts =
      [headers: [{"Cookie", Settings.get("wargear_cookie") || ""}], receive_timeout: 30_000] ++
        Proxy.req_options() ++ Application.get_env(:spitegear, :join_screen_req_options, [])

    case Req.get("https://www.wargear.net/games/join/#{game_id}", [decode_body: false] ++ opts) do
      {:ok, %{status: 200, body: body}} ->
        cond do
          not String.contains?(body, "login_required=1") ->
            parse(body)

          retried? ->
            {:error, :session_expired}

          true ->
            Login.refresh_cookie()
            fetch(game_id, true)
        end

      {:ok, %{status: status}} ->
        {:error, {:http, status}}

      {:error, reason} ->
        {:error, reason}
    end
  end
end
