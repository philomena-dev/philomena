defmodule PhilomenaWeb.Post.PreviewHTML do
  use PhilomenaWeb, :html
  alias PhilomenaWeb.UserAttributionHTML
  embed_templates "preview/*"
end
