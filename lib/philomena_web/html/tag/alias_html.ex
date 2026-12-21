defmodule PhilomenaWeb.Tag.AliasHTML do
  use PhilomenaWeb, :html

  def alias_target(%{aliased_tag: nil}), do: ""
  def alias_target(%{aliased_tag: tag}), do: tag.name
  embed_templates "alias/*"
end
