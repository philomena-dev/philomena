defmodule PhilomenaWeb.Api.Rss.WatchedController do
  use PhilomenaWeb, :controller

  alias Philomena.Images

  action_fallback PhilomenaWeb.FallbackController

  def index(conn, _params) do
    scope = PhilomenaWeb.ImageScope.search_scope(conn)

    with {:ok, images} <- Images.list_watched_images(conn.assigns.actor, scope) do
      conn
      |> put_view(PhilomenaWeb.Api.Rss.WatchedRSS)
      |> render(:index, layout: false, images: images)
    end
  end
end
