defmodule PhilomenaWeb.AdminCountersPlug do
  @moduledoc """
  This plug stores the counts used by the admin bar.
  ## Example
      plug PhilomenaWeb.AdminCountersPlug
  """

  alias Philomena.DuplicateReports
  alias Philomena.Reports
  alias Philomena.ArtistLinks
  alias Philomena.DnpEntries
  alias Philomena.Images

  import Plug.Conn, only: [assign: 3]

  @doc false
  @spec init(any()) :: any()
  def init(opts), do: opts

  @doc false
  @spec call(Plug.Conn.t()) :: Plug.Conn.t()
  def call(conn), do: call(conn, nil)

  @doc false
  @spec call(Plug.Conn.t(), any()) :: Plug.Conn.t()
  def call(conn, _opts) do
    actor = conn.assigns.actor
    counters = admin_counters(actor, staff?(actor.user))

    assign(conn, :admin_counters, counters)
  end

  defp admin_counters(_actor, false),
    do: nil

  defp admin_counters(actor, true) do
    %{
      pending_approvals: Images.count_pending_approvals(actor),
      duplicate_reports: DuplicateReports.count_duplicate_reports(actor),
      reports: Reports.count_open_reports(actor),
      artist_links: ArtistLinks.count_artist_links(actor.user),
      dnp_entries: DnpEntries.count_dnp_entries(actor)
    }
  end

  defp staff?(%{role: role}) when role in ["assistant", "moderator", "admin"], do: true
  defp staff?(_user), do: false
end
