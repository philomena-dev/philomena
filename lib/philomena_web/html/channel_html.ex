defmodule PhilomenaWeb.ChannelHTML do
  use PhilomenaWeb, :html

  alias PhilomenaWeb.PaginationHTML

  def channel_image(%{thumbnail_url: thumbnail_url}) do
    PhilomenaProxy.Camo.image_url(thumbnail_url || "https://picarto.tv/images/missingthumb.jpg")
  end

  embed_templates "channel/*"
end
