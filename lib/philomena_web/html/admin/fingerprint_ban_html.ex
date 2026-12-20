defmodule PhilomenaWeb.Admin.FingerprintBanHTML do
  use PhilomenaWeb, :html

  alias PhilomenaWeb.PaginationHTML
  import PhilomenaWeb.Admin.BanHTML
  embed_templates "fingerprint_ban/*"
end
