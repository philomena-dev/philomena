defmodule PhilomenaWeb.TopicHTML do
  use PhilomenaWeb, :html
  alias PhilomenaWeb.AdvertHTML
  alias PhilomenaWeb.BanHTML
  alias PhilomenaWeb.MarkdownHTML
  alias PhilomenaWeb.PaginationHTML
  alias PhilomenaWeb.PostHTML
  alias PhilomenaWeb.UserAttributionHTML
  embed_templates "topic/*"
end
