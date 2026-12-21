defmodule PhilomenaWeb.Admin.UserBanHTML do
  use PhilomenaWeb, :html

  alias PhilomenaWeb.PaginationHTML
  import PhilomenaWeb.Admin.BanHTML

  embed_templates "user_ban/*"
end
