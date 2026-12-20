defmodule PhilomenaWeb.AdvertHTML do
  use PhilomenaWeb, :html

  def advert_image_url(%{image: image}) do
    advert_url_root() <> "/" <> image
  end

  def advert_image_url(_), do: nil

  defp advert_url_root do
    Application.get_env(:philomena, :advert_url_root)
  end

  embed_templates "advert/*"
end
