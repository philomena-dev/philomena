defmodule PhilomenaWeb.ForumHTML do
  use PhilomenaWeb, :html
  alias PhilomenaWeb.PaginationHTML
  alias PhilomenaWeb.UserAttributionHTML
  embed_templates "forum/*"
end
