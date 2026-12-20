defmodule PhilomenaWeb.Api.Json.TagJSON do
  alias PhilomenaWeb.Api.Json.DnpJSON

  def index(%{tags: tags, total: total} = assigns) do
    %{
      tags: Enum.map(tags, fn t -> Map.merge(assigns, %{tag: t}) |> tag() end),
      total: total
    }
  end

  def show(%{tag: tag} = assigns) do
    %{tag: Map.merge(assigns, %{tag: tag}) |> tag()}
  end

  def tag(%{tag: tag} = assigns) do
    %{
      id: tag.id,
      name: tag.name,
      slug: tag.slug,
      description: tag.description,
      short_description: tag.short_description,
      images: tag.images_count,
      spoiler_image_uri: tag_image(tag),
      namespace: tag.namespace,
      name_in_namespace: tag.name_in_namespace,
      category: tag.category,
      aliased_tag: aliased_tag(tag),
      aliases: Enum.map(tag.aliases, & &1.slug),
      implied_tags: Enum.map(tag.implied_tags, & &1.slug),
      implied_by_tags: Enum.map(tag.implied_by_tags, & &1.slug),
      dnp_entries:
        Enum.map(tag.dnp_entries, fn d -> Map.merge(assigns, %{dnp: d}) |> DnpJSON.dnp() end)
    }
  end

  defp aliased_tag(%{aliased_tag: nil}), do: nil
  defp aliased_tag(%{aliased_tag: t}), do: t.slug

  # TODO: copied from Tag.Fetch
  defp tag_image(%{image: image}) when image not in [nil, ""],
    do: tag_url_root() <> "/" <> image

  defp tag_image(_other),
    do: nil

  defp tag_url_root do
    Application.get_env(:philomena, :tag_url_root)
  end
end
