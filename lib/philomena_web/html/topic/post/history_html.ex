defmodule PhilomenaWeb.Topic.Post.HistoryHTML do
  use PhilomenaWeb, :html
  alias PhilomenaWeb.UserAttributionHTML
  embed_templates "history/*"
end
