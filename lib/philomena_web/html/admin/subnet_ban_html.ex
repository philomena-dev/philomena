defmodule PhilomenaWeb.Admin.SubnetBanHTML do
  use PhilomenaWeb, :html

  alias PhilomenaWeb.PaginationHTML
  import PhilomenaWeb.Admin.BanHTML

  embed_templates "subnet_ban/*"
end
