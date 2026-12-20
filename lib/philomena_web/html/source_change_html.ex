defmodule PhilomenaWeb.SourceChangeHTML do
  use PhilomenaWeb, :html

  alias PhilomenaWeb.ImageHTML
  alias PhilomenaWeb.UserAttributionHTML

  def staff?(source_change),
    do:
      not is_nil(source_change.user) and not Philomena.Attribution.anonymous?(source_change) and
        source_change.user.role != "user" and not source_change.user.hide_default_role

  def user_column_class(source_change) do
    if staff?(source_change) do
      "success"
    else
      nil
    end
  end

  embed_templates "source_change/*"
end
