defmodule PhilomenaWeb.CommentHTML do
  use PhilomenaWeb, :html

  alias Philomena.Comments.Comment
  alias PhilomenaWeb.DocumentationHTML
  alias PhilomenaWeb.ImageHTML
  alias PhilomenaWeb.PaginationHTML
  alias PhilomenaWeb.PostHTML
  alias PhilomenaWeb.UserAttributionHTML

  embed_templates "comment/*"
end
