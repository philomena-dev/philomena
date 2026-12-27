defmodule PhilomenaWeb.CommissionHTML do
  use PhilomenaWeb, :html

  alias PhilomenaWeb.ImageHTML
  alias PhilomenaWeb.PaginationHTML
  alias PhilomenaWeb.UserAttributionHTML

  alias Philomena.Commissions.Commission
  alias Philomena.Commissions.QueryForm

  def categories, do: [[key: "-", value: ""] | Commission.categories()]
  def types, do: Commission.types()

  def commission_scope(%Ecto.Changeset{data: %QueryForm{} = query_form}) do
    QueryForm.scope(query_form)
  end

  embed_templates "commission/*"
end
