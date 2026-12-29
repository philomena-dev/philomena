defmodule PhilomenaWeb.FilterHTML do
  use PhilomenaWeb, :html
  alias PhilomenaWeb.DocumentationHTML
  alias PhilomenaWeb.PaginationHTML
  alias PhilomenaWeb.TagHTML
  alias PhilomenaWeb.UserAttributionHTML
  embed_templates "filter/*"
end
