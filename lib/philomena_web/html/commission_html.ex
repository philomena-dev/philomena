defmodule PhilomenaWeb.CommissionHTML do
  use PhilomenaWeb, :html

  alias PhilomenaWeb.ImageHTML
  alias PhilomenaWeb.PaginationHTML
  alias PhilomenaWeb.UserAttributionHTML
  alias Philomena.Commissions.Commission

  def categories, do: [[key: "-", value: ""] | Commission.categories()]
  def types, do: Commission.types()
  embed_templates "commission/*"
end
