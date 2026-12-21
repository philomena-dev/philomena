defmodule PhilomenaWeb.Api.Rss.WatchedHTML do
  use PhilomenaWeb, :html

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
end
