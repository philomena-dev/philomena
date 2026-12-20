defmodule PhilomenaWeb.Image.ComparisonHTML do
  use PhilomenaWeb, :html

  alias PhilomenaWeb.ImageHTML
  alias Philomena.DuplicateReports.Comparison

  def comparison_url(conn, image),
    do: ImageHTML.thumb_url(image, can?(conn, :show, image), :full)

  defdelegate largest_dimensions(images), to: Comparison
  embed_templates "comparison/*"
end
