defmodule PhilomenaWeb.Image.RelatedHTML do
  use PhilomenaWeb, :html
  alias PhilomenaWeb.ImageHTML
  embed_templates "related/*"
end
