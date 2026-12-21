defmodule PhilomenaWeb.ActivityHTML do
  use PhilomenaWeb, :html
  alias PhilomenaWeb.ImageHTML
  alias PhilomenaWeb.UserAttributionHTML
  embed_templates "activity/*"
end
