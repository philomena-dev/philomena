defmodule PhilomenaWeb.Image.CommentHTML do
  use PhilomenaWeb, :html
  alias PhilomenaWeb.CommentHTML
  alias PhilomenaWeb.MarkdownHTML
  alias PhilomenaWeb.PaginationHTML
  embed_templates "comment/*"
end
