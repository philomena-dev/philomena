defmodule PhilomenaWeb.Tag.ImageHTML do
  use PhilomenaWeb, :html

  alias PhilomenaWeb.TagHTML

  defp tag_image(tag),
    do: TagHTML.tag_image(tag)

  embed_templates "image/*"
end
