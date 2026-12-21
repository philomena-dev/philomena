defmodule PhilomenaWeb.NotificationHTML do
  use PhilomenaWeb, :html

  alias PhilomenaWeb.ImageHTML
  alias PhilomenaWeb.UserAttributionHTML

  def name_of_category(category) do
    case category do
      :channel_live ->
        "Live channels"

      :forum_post ->
        "New replies in topics"

      :forum_topic ->
        "New topics"

      :gallery_image ->
        "Updated galleries"

      :image_comment ->
        "New replies on images"

      :image_merge ->
        "Image merges"
    end
  end

  embed_templates "notification/*"
end
