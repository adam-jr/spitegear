defmodule Spitegear.MessageTemplates do
  @moduledoc false
  import Ecto.Query
  alias Spitegear.MessageTemplate
  alias Spitegear.Repo
  alias Spitegear.Settings
  alias Spitegear.Slack.API

  @keys ~w(next_turn kind_reminder_0 kind_reminder_1 kind_reminder_2 kind_reminder_3 kind_reminder_4 player_moving player_died game_winners game_winners_gif first_round round_complete)a

  def all_keys, do: @keys

  # --- Default templates (used as fallback and shown in admin UI) ---

  def default_template(:next_turn),
    do:
      "*Turn %{round}.%{turn_number} • Overall Turn %{overall_turn}* • Seat %{seat_number}  — <%{player_slack}>, you're up in <%{game_url}|🗺️ %{game_name}> · <%{spitegear_url}|📊 Live game stats>"

  def default_template(:kind_reminder_0),
    do:
      "Fly, you fool! <%{player_slack}> <%{game_url}|🗺️ %{game_name}> · <%{spitegear_url}|📊 Live game stats> 🎖️"

  def default_template(:kind_reminder_1),
    do:
      "<%{player_slack}> All we have to decide is what to do with the time that is given us. <%{game_url}|🗺️ %{game_name}> · <%{spitegear_url}|📊 Live game stats>"

  def default_template(:kind_reminder_2),
    do:
      "<%{player_slack}> Alright then, keep your secrets <%{game_url}|🗺️ %{game_name}> · <%{spitegear_url}|📊 Live game stats>"

  def default_template(:kind_reminder_3),
    do:
      "Let us be done with it! Come on, Mr. <%{player_slack}>! I can't carry it for you, but I can carry you! <%{game_url}|🗺️ %{game_name}> · <%{spitegear_url}|📊 Live game stats>"

  def default_template(:kind_reminder_4),
    do:
      "<%{player_slack}> Death! Death! Death!\nForth Eorlingas! <%{game_url}|🗺️ %{game_name}> · <%{spitegear_url}|📊 Live game stats> ⚖️"

  def default_template(:player_moving),
    do: "%{player_handle} is continuing his journey..."

  def default_template(:player_died),
    do: "<%{player_slack}> was felled in <%{game_url}|🗺️ %{game_name}>"

  def default_template(:game_winners),
    do: "%{players_slack} won <%{game_url}|🗺️ %{game_name}> :tada: <!channel>"

  def default_template(:game_winners_gif),
    do:
      "https://media4.giphy.com/media/v1.Y2lkPTc5MGI3NjExdDd1enhkZmtqdm1hajc5dm1xdm9kMXZsbG1qMGR0cjg3bm94eGE1aiZlcD12MV9pbnRlcm5hbF9naWZfYnlfaWQmY3Q9Zw/zCME2Cd20Czvy/giphy.gif"

  def default_template(:first_round),
    do: "⚔️ Round 1 begins! <%{game_url}|🗺️ %{game_name}>"

  def default_template(:round_complete),
    do: "⚔️ Round %{round} complete — round %{next_round} begins! <%{game_url}|🗺️ %{game_name}>"

  # --- Default senders ---

  @ring_icon_url "https://i1.sndcdn.com/artworks-000129812104-flg1q9-t500x500.jpg"

  # Keys (or fields) not listed here use `Spitegear.Slack.API.default_sender/0`.
  @default_senders %{
    "next_turn" => %{icon_url: @ring_icon_url},
    "kind_reminder_0" => %{icon_url: @ring_icon_url},
    "kind_reminder_1" => %{icon_url: @ring_icon_url},
    "kind_reminder_2" => %{
      name: "Mr. Frodo",
      icon_url: "https://images.meme-arsenal.com/9b4cfb1c00ad7712f5cebe9aced114e8.jpg"
    },
    "kind_reminder_3" => %{
      name: "Sam",
      icon_url:
        "https://encrypted-tbn0.gstatic.com/images?q=tbn:ANd9GcS66sjBiDSgmVmNtqR609tAwiCl180GgPsUlLqDk1Nbr6UKTk3WgzZkiyD2&s=10"
    },
    "kind_reminder_4" => %{
      name: "Theoden",
      icon_url:
        "https://encrypted-tbn0.gstatic.com/images?q=tbn:ANd9GcT-v1ivqKAWcvXJzJeB6wAVg8Dd8-lJs-lwJMRzxVqoC0845nzbR-BkMgM6&s=10"
    }
  }

  def default_sender(key),
    do: Map.merge(API.default_sender(), Map.get(@default_senders, to_string(key), %{}))

  def available_vars(:next_turn),
    do:
      ~w(player_slack round turn_number overall_turn seat_number game_name game_url spitegear_url)

  def available_vars(key)
      when key in ~w(kind_reminder_0 kind_reminder_1 kind_reminder_2 kind_reminder_3 kind_reminder_4)a,
      do: ~w(player_slack reminders game_name game_url spitegear_url)

  def available_vars(:player_moving), do: ~w(player_handle)
  def available_vars(:player_died), do: ~w(player_slack game_name game_url)
  def available_vars(:game_winners), do: ~w(players_slack game_name game_url)
  def available_vars(:game_winners_gif), do: []
  def available_vars(:first_round), do: ~w(game_name game_url)
  def available_vars(:round_complete), do: ~w(round next_round game_name game_url)

  # --- High-level builders (called from GamePoller) ---

  def next_turn(state, round_info) do
    vs = state.current_view_screen
    current_player = vs && vs.current_player

    render(
      :next_turn,
      %{
        player_slack: current_player && current_player.slack_name,
        round: round_info.current_round,
        turn_number: round_info.turn_number_within_round,
        overall_turn: round_info.overall_turn_number,
        seat_number: current_player && current_player.seat_number,
        game_name: vs && vs.game_name,
        game_url: game_url(state.game_id),
        spitegear_url: spitegear_game_url(state.game_id)
      },
      state.game_id
    )
  end

  def kind_reminder(turn, game_name) do
    key = :"kind_reminder_#{min(turn.reminders, 4)}"

    render(
      key,
      %{
        player_slack: turn.player.slack_name,
        reminders: turn.reminders,
        game_name: game_name,
        game_url: game_url(turn.game_id),
        spitegear_url: spitegear_game_url(turn.game_id)
      },
      turn.game_id
    )
  end

  def kind_reminder(turn, player_slack, game_name) do
    key = :"kind_reminder_#{min(turn.reminders, 4)}"

    render(
      key,
      %{
        player_slack: player_slack,
        reminders: turn.reminders,
        game_name: game_name,
        game_url: game_url(turn.game_id),
        spitegear_url: spitegear_game_url(turn.game_id)
      },
      turn.game_id
    )
  end

  def player_moving(player, game_id) do
    render(
      :player_moving,
      %{
        player_handle: String.trim_leading(player.slack_name, "@")
      },
      game_id
    )
  end

  def player_died(player, game_id, game_name) do
    render(
      :player_died,
      %{
        player_slack: player.slack_name,
        game_name: game_name,
        game_url: game_url(game_id)
      },
      game_id
    )
  end

  def game_winners_blocks(players, game_id, game_name) do
    players_slack = Enum.map_join(players, " and ", &"<#{&1.slack_name}>")
    gif_url = render(:game_winners_gif, %{}, game_id)

    text =
      render(
        :game_winners,
        %{players_slack: players_slack, game_name: game_name, game_url: game_url(game_id)},
        game_id
      )

    blocks = [
      %{"type" => "section", "text" => %{"type" => "mrkdwn", "text" => text}},
      %{"type" => "image", "image_url" => gif_url, "alt_text" => "celebration"}
    ]

    {blocks, text}
  end

  def first_round(game_id, game_name) do
    render(:first_round, %{game_name: game_name, game_url: game_url(game_id)}, game_id)
  end

  def round_complete(game_id, round, game_name) do
    render(
      :round_complete,
      %{
        round: round,
        next_round: round + 1,
        game_name: game_name,
        game_url: game_url(game_id)
      },
      game_id
    )
  end

  # --- Test rendering ---

  def render_sample(key, game_id) when is_binary(key),
    do: render_sample(String.to_existing_atom(key), game_id)

  def render_sample(key, game_id) do
    slack_name = Settings.get("admin_slack_name") || "@testplayer"
    render(key, sample_vars(key, game_id, slack_name), game_id)
  end

  defp sample_vars(:next_turn, game_id, slack_name) do
    %{
      player_slack: slack_name,
      round: 3,
      turn_number: 2,
      overall_turn: 8,
      seat_number: 3,
      game_name: "Test Game",
      game_url: game_url(game_id || "00000000"),
      spitegear_url: spitegear_game_url(game_id || "00000000")
    }
  end

  defp sample_vars(key, game_id, slack_name)
       when key in ~w(kind_reminder_0 kind_reminder_1 kind_reminder_2 kind_reminder_3 kind_reminder_4)a do
    n = key |> to_string() |> String.split("_") |> List.last() |> String.to_integer()

    %{
      player_slack: slack_name,
      reminders: n,
      game_name: "Test Game",
      game_url: game_url(game_id || "00000000"),
      spitegear_url: spitegear_game_url(game_id || "00000000")
    }
  end

  defp sample_vars(:player_moving, _game_id, slack_name) do
    %{player_handle: String.trim_leading(slack_name, "@")}
  end

  defp sample_vars(:player_died, game_id, slack_name) do
    %{
      player_slack: slack_name,
      game_name: "Test Game",
      game_url: game_url(game_id || "00000000")
    }
  end

  defp sample_vars(:game_winners, game_id, slack_name) do
    %{
      players_slack: "<#{slack_name}>",
      game_name: "Test Game",
      game_url: game_url(game_id || "00000000"),
      gif_url: render(:game_winners_gif, %{}, game_id)
    }
  end

  defp sample_vars(:first_round, game_id, _slack_name) do
    %{game_name: "Test Game", game_url: game_url(game_id || "00000000")}
  end

  defp sample_vars(:round_complete, game_id, _slack_name) do
    %{round: 5, next_round: 6, game_name: "Test Game", game_url: game_url(game_id || "00000000")}
  end

  # --- DB access ---

  def get(key, game_id) do
    key = to_string(key)
    fetch(key, game_id) || fetch(key, nil)
  end

  def get_exact(key, game_id) do
    fetch(to_string(key), game_id)
  end

  def put(key, template_str, game_id \\ nil) do
    key = to_string(key)

    case fetch(key, game_id) do
      nil ->
        Repo.insert(%MessageTemplate{key: key, template: template_str, game_id: game_id})

      existing ->
        Repo.update(Ecto.Changeset.change(existing, template: template_str))
    end
  end

  @doc """
  Returns the Slack sender (`%{name:, icon_url:}`) to post `key`'s messages
  with — a game-specific override if set, else the global override, else
  `default_sender/1`.
  """
  def get_sender(key, game_id) do
    key = to_string(key)
    row = fetch(key, game_id) || fetch(key, nil)
    default = default_sender(key)

    %{
      name: (row && nilify(row.sender_name)) || default.name,
      icon_url: (row && nilify(row.sender_icon_url)) || default.icon_url
    }
  end

  @doc "Saves a per-key Slack sender override. Blank fields clear the override."
  def put_sender(key, sender_name, sender_icon_url, game_id \\ nil) do
    key = to_string(key)
    attrs = %{sender_name: nilify(sender_name), sender_icon_url: nilify(sender_icon_url)}

    case fetch(key, game_id) do
      nil ->
        template_str = default_template(String.to_existing_atom(key))

        %MessageTemplate{}
        |> MessageTemplate.changeset(
          Map.merge(attrs, %{key: key, template: template_str, game_id: game_id})
        )
        |> Repo.insert()

      existing ->
        existing
        |> MessageTemplate.changeset(attrs)
        |> Repo.update()
    end
  end

  @doc """
  Resets `key`'s template text to the default. If a sender override is set on
  the same row, keeps the row (just updates the text) so the sender override
  survives; otherwise deletes the row entirely.
  """
  def reset_template(key, game_id \\ nil) do
    key = to_string(key)

    case fetch(key, game_id) do
      nil ->
        :ok

      %MessageTemplate{sender_name: nil, sender_icon_url: nil} = row ->
        Repo.delete(row) && :ok

      row ->
        row
        |> MessageTemplate.changeset(%{template: default_template(String.to_existing_atom(key))})
        |> Repo.update()

        :ok
    end
  end

  @doc """
  Clears `key`'s sender override, falling back to the global/default sender.
  If the template text is still the default, deletes the row entirely;
  otherwise keeps the row (just clears the sender fields).
  """
  def reset_sender(key, game_id \\ nil) do
    key = to_string(key)

    case fetch(key, game_id) do
      nil ->
        :ok

      %MessageTemplate{template: template} = row ->
        if template == default_template(String.to_existing_atom(key)) do
          Repo.delete(row) && :ok
        else
          row
          |> MessageTemplate.changeset(%{sender_name: nil, sender_icon_url: nil})
          |> Repo.update()

          :ok
        end
    end
  end

  def list_global do
    Repo.all(from(t in MessageTemplate, where: is_nil(t.game_id)))
    |> Map.new(&{&1.key, row_summary(&1)})
  end

  def list_for_game(game_id) do
    Repo.all(from(t in MessageTemplate, where: t.game_id == ^game_id))
    |> Map.new(&{&1.key, row_summary(&1)})
  end

  # --- Private ---

  defp row_summary(row) do
    %{template: row.template, sender_name: row.sender_name, sender_icon_url: row.sender_icon_url}
  end

  defp nilify(nil), do: nil
  defp nilify(""), do: nil
  defp nilify(s), do: s

  defp fetch(key, nil) do
    Repo.one(from(t in MessageTemplate, where: t.key == ^key and is_nil(t.game_id)))
  end

  defp fetch(key, game_id) do
    Repo.get_by(MessageTemplate, key: key, game_id: game_id)
  end

  defp render(key, vars, game_id) do
    template_str =
      case get(key, game_id) do
        nil -> default_template(key)
        t -> t.template
      end

    interpolate(template_str, vars)
  end

  defp interpolate(template, vars) do
    Enum.reduce(vars, template, fn {k, v}, acc ->
      String.replace(acc, "%{#{k}}", to_string(v))
    end)
  end

  defp game_url(game_id), do: "https://www.wargear.net/games/view/#{game_id}"

  defp spitegear_game_url(game_id), do: SpitegearWeb.Endpoint.url() <> "/games/#{game_id}"
end
