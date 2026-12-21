defmodule PhilomenaWeb.Profile.DescriptionHTML do
  use PhilomenaWeb, :html
  alias PhilomenaWeb.MarkdownHTML
  embed_templates "description/*"
end
