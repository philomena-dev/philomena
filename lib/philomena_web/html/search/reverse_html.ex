defmodule PhilomenaWeb.Search.ReverseHTML do
  use PhilomenaWeb, :html
  alias PhilomenaWeb.ImageHTML
  alias PhilomenaWeb.PaginationHTML
  embed_templates "reverse/*"
end
