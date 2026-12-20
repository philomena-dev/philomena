defmodule PhilomenaWeb.AvatarHTML do
  use PhilomenaWeb, :html
  alias PhilomenaWeb.UserAttributionHTML
  embed_templates "avatar/*"
end
