defmodule PhilomenaWeb.Profile.CommissionHTML do
  use PhilomenaWeb, :html

  alias PhilomenaWeb.ImageHTML
  alias PhilomenaWeb.UserAttributionHTML
  alias Philomena.Commissions.Commission

  def categories, do: Commission.categories()

  def current?(%{id: id}, %{id: id}), do: true
  def current?(_user1, _user2), do: false

  embed_templates "commission/*"
end
