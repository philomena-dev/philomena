defmodule PhilomenaWeb.MessageHTML do
  use PhilomenaWeb, :html
  alias PhilomenaWeb.UserAttributionHTML
  embed_templates "message/*"
end
