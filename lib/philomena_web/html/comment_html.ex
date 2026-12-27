defmodule PhilomenaWeb.CommentHTML do
  use PhilomenaWeb, :html

  alias PhilomenaWeb.DocumentationHTML
  alias PhilomenaWeb.ImageHTML
  alias PhilomenaWeb.PaginationHTML
  alias PhilomenaWeb.PostHTML
  alias PhilomenaWeb.UserAttributionHTML

  def staff?(%{role: role}), do: role != "user"
  def staff?(_), do: false

  embed_templates "comment/*"
end
