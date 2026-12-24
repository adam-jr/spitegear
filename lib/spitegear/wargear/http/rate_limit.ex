defmodule Spitegear.Wargear.HTTP.RateLimit do
  @moduledoc """
  Sliding-window limit on agent page fetches, so agents can't get the site
  blocked by wargear.net.
  """

  use Agent

  @limit 30
  @window_ms 60_000

  def start_link(_opts), do: Agent.start_link(fn -> [] end, name: __MODULE__)

  @doc "Records a request made at `now` (milliseconds) if the limit allows it."
  @spec allow?(integer()) :: boolean()
  def allow?(now \\ System.monotonic_time(:millisecond)) do
    Agent.get_and_update(__MODULE__, fn times ->
      recent = Enum.filter(times, &(now - &1 < @window_ms))

      if length(recent) < @limit do
        {true, [now | recent]}
      else
        {false, recent}
      end
    end)
  end
end
