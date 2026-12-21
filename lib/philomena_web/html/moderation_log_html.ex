defmodule PhilomenaWeb.ModerationLogHTML do
  use PhilomenaWeb, :html
  alias PhilomenaWeb.PaginationHTML
  alias PhilomenaWeb.UserAttributionHTML
  embed_templates "moderation_log/*"
end
