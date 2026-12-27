defmodule Spitegear.QuietHours do
  @moduledoc """
  The hours when reminders are held back: 00:00 up to 07:00 America/Chicago.

  Only reminders observe them. Game polling and other messages run at all hours.
  """

  @end_hour 7

  @doc "Returns `true` when `now` falls within quiet hours."
  @spec quiet?(DateTime.t()) :: boolean()
  def quiet?(now \\ DateTime.utc_now()) do
    case DateTime.shift_zone(now, "America/Chicago") do
      {:ok, chicago} -> chicago.hour < @end_hour
      _ -> false
    end
  end
end
