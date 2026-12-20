defmodule PhilomenaWeb.SearchHTML do
  use PhilomenaWeb, :html

  alias PhilomenaWeb.ImageHTML
  alias PhilomenaWeb.ImageScope

  def scope(conn), do: ImageScope.scope(conn)
  def hides_images?(conn), do: can?(conn, :hide, %Philomena.Images.Image{})

  embed_templates "search/*"
end
