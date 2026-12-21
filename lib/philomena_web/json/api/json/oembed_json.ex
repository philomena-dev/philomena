defmodule PhilomenaWeb.Api.Json.OembedJSON do
  def show(%{image: image}) do
    {thumbnail_url, {thumbnail_width, thumbnail_height}} =
      PhilomenaWeb.ImageHTML.thumb_url_size(image, false, :large)

    %{
      type: "photo",
      version: "1.0",
      title: "##{image.id} - #{PhilomenaWeb.ImageHTML.tag_list(image)} - Derpibooru",
      author_name: artist_tags(image.tags),
      author_url: PhilomenaWeb.ImageHTML.image_first_source(image),
      provider_name: "Derpibooru",
      provider_url: PhilomenaWeb.Endpoint.url(),
      # 2 hours
      cache_age: 7200,
      thumbnail_url: thumbnail_url,
      thumbnail_width: thumbnail_width,
      thumbnail_height: thumbnail_height,
      url: PhilomenaWeb.ImageHTML.pretty_url(image, true, false),
      width: image.image_width,
      height: image.image_height,
      derpibooru_id: image.id,
      derpibooru_score: image.score,
      derpibooru_comments: image.comments_count,
      derpibooru_tags: Enum.map(image.tags, & &1.name)
    }
  end

  defp artist_tags(tags) do
    tags
    |> Enum.filter(&(&1.namespace == "artist"))
    |> Enum.map_join(", ", & &1.name_in_namespace)
  end
end
