defmodule PhilomenaWeb.Profile.Commission.ItemHTML do
  use PhilomenaWeb, :html

  alias Philomena.Commissions.Commission

  def types, do: Commission.types()
  embed_templates "item/*"
end
