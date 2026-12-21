defmodule PhilomenaWeb.Api.Json.Filter.SystemFilterController do
  use PhilomenaWeb, :controller

  alias Philomena.Filters

  def index(conn, _params) do
    with {:ok, system_filters} <-
           Filters.system_filters(conn.assigns.actor, conn.assigns.scrivener) do
      conn
      |> put_view(PhilomenaWeb.Api.Json.FilterJSON)
      |> render(:index, filters: system_filters, total: system_filters.total_entries)
    end
  end
end
