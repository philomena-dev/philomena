defmodule PhilomenaWeb.PostHTML do
  alias Philomena.Attribution
  alias Philomena.Attribution.AnonymousName

  use PhilomenaWeb, :html

  alias PhilomenaWeb.DocumentationHTML
  alias PhilomenaWeb.PaginationHTML
  alias PhilomenaWeb.UserAttributionHTML
  def staff?(%{role: role}), do: role != "user"
  def staff?(_), do: false

  def markdown_safe_author(object) do
    Philomena.Markdown.escape("@" <> author_name(object))
  end

  defp author_name(object) do
    if Attribution.anonymous?(object) || !object.user do
      AnonymousName.generate(object)
    else
      object.user.name
    end
  end

  embed_templates "post/*"
end
