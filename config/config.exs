# This file is responsible for configuring your application
# and its dependencies with the aid of the Config module.
#
# This configuration file is loaded before any dependency and
# is restricted to this project.

# General application configuration
import Config

config :elixir, :time_zone_database, Tz.TimeZoneDatabase

config :spitegear,
  ecto_repos: [Spitegear.Repo],
  generators: [timestamp_type: :utc_datetime]

# Configures the endpoint
config :spitegear, SpitegearWeb.Endpoint,
  url: [host: "localhost"],
  adapter: Bandit.PhoenixAdapter,
  render_errors: [
    formats: [html: SpitegearWeb.ErrorHTML, json: SpitegearWeb.ErrorJSON],
    layout: false
  ],
  pubsub_server: Spitegear.PubSub,
  live_view: [signing_salt: "a0i7pEAm"]

# Configures the mailer
#
# By default it uses the "Local" adapter which stores the emails
# locally. You can see the emails in your browser, at "/dev/mailbox".
#
# For production it's recommended to configure a different adapter
# at the `config/runtime.exs`.
config :spitegear, Spitegear.Mailer, adapter: Swoosh.Adapters.Local

# Configure esbuild (the version is required)
config :esbuild,
  version: "0.28.2",
  spitegear: [
    args:
      ~w(js/app.js --bundle --target=es2017 --outdir=../priv/static/assets --external:/fonts/* --external:/images/*),
    cd: Path.expand("../assets", __DIR__),
    env: %{"NODE_PATH" => Path.expand("../deps", __DIR__)}
  ]

# Configure tailwind (the version is required)
config :tailwind,
  version: "3.4.19",
  spitegear: [
    args: ~w(
      --config=tailwind.config.js
      --input=css/app.css
      --output=../priv/static/assets/app.css
    ),
    cd: Path.expand("../assets", __DIR__)
  ]

# Configures Elixir's Logger
config :logger, :console,
  format: "$time $metadata[$level] $message\n",
  metadata: [:request_id]

# Use Jason for JSON parsing in Phoenix
config :phoenix, :json_library, Jason

# Watch the Slack channel for new game links (see Spitegear.Worker.SlackGamePoller)
config :spitegear, :poll_slack_for_games, true

# Remind invited players to join (see Spitegear.Worker.JoinReminder)
config :spitegear, :remind_unjoined_players, true

config :spitegear, Spitegear.Slack.API,
  auth_token: System.get_env("SLACK_AUTH_TOKEN"),
  url: URI.parse("https://slack.com"),
  channel: "spitegear",
  endpoints: [
    post_message: "/api/chat.postMessage",
    list_channels: "/api/conversations.list",
    read_channel: "/api/conversations.history",
    list_users: "/api/users.list",
    open_conversation: "/api/conversations.open"
  ],
  channel_ids: [
    spitegear: "C014W8DN81X",
    spitegear_test: "C07EC4D76JW",
    spitegear_alerts: "C0B151XKGPR"
  ],
  dm_ids: [
    adam: "D014TFY2K6W"
  ],
  user_ids: [
    adam: "U1LBVMGUU"
  ]

config :spitegear, Spitegear.TradingView.API,
  url: URI.parse("https://scanner.tradingview.com"),
  endpoints: [
    crypto_coins: "/coin/scan"
  ]

config :spitegear, Spitegear.Scheduler,
  jobs: [
    cookie_refresh: [
      # 3am on the 1st and 15th of each month (~every 2 weeks)
      schedule: "0 3 1,15 * *",
      task: {Spitegear.Wargear.HTTP.Login, :refresh_cookie, []}
    ],
    prune_live_game_state_snapshots: [
      # 2am daily
      schedule: "0 2 * * *",
      task: {Spitegear.LiveGameState.SnapshotPruner, :run, []}
    ]
  ]

config :spitegear, :env, config_env()

# Import environment specific config. This must remain at the bottom
# of this file so it overrides the configuration defined above.
import_config "#{config_env()}.exs"
