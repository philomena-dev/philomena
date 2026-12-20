defmodule PhilomenaWeb.Api.Rss.WatchedRSS do
  use PhilomenaWeb, :verified_routes
  import Phoenix.Template, only: [embed_templates: 1]

  alias PhilomenaWeb.ImageHTML

  def last_build_date do
    DateTime.utc_now()
    |> DateTime.to_iso8601()
  end

  def medium_url(image) do
    image
    |> ImageHTML.thumb_urls(false)
    |> Map.get(:medium)
  end

  embed_templates "watched/*"
end
