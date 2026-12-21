defmodule PhilomenaWeb.Admin.BadgeHTML do
  use PhilomenaWeb, :html

  alias PhilomenaWeb.PaginationHTML
  alias PhilomenaWeb.ProfileHTML

  defp badge_image(badge, options),
    do: ProfileHTML.badge_image(badge, options)

  embed_templates "badge/*"
end
