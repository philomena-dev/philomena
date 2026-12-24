defmodule Philomena.ModerationLogHelpers do
  @moduledoc """
  Queries and assertions for the moderation logs in the current test transaction.
  """

  import Ecto.Query
  import ExUnit.Assertions

  alias Philomena.ModerationLogs.ModerationLog
  alias Philomena.Repo

  def only_moderation_log!, do: Repo.one!(ModerationLog)

  def moderation_log_count, do: Repo.aggregate(ModerationLog, :count)

  def no_moderation_logs! do
    assert moderation_log_count() == 0
  end

  def last_moderation_log do
    ModerationLog |> order_by(desc: :id) |> limit(1) |> Repo.one()
  end
end
