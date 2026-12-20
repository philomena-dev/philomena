defmodule PhilomenaWeb.Api.Json.ProfileJSON do
  alias PhilomenaWeb.Api.Json.ArtistLinkJSON
  alias PhilomenaWeb.Api.Json.AwardJSON

  def show(%{user: user} = assigns) do
    %{user: Map.merge(assigns, %{profile: user}) |> profile()}
  end

  def profile(%{user: user} = assigns) do
    %{
      id: user.id,
      name: user.name,
      slug: user.slug,
      role: role(user),
      description: user.description,
      avatar_url: avatar_url(user),
      created_at: user.created_at,
      comments_count: user.comments_count,
      uploads_count: user.images_count,
      posts_count: user.posts_count,
      topics_count: user.topics_count,
      links:
        Enum.map(user.public_links, fn a ->
          Map.merge(assigns, %{artist_link: a}) |> ArtistLinkJSON.artist_link()
        end),
      awards:
        Enum.map(user.awards, fn a -> Map.merge(assigns, %{award: a}) |> AwardJSON.award() end)
    }
  end

  defp role(%{hide_default_role: true}) do
    "user"
  end

  defp role(user) do
    user.role
  end

  defp avatar_url(%{avatar: nil}) do
    nil
  end

  defp avatar_url(user) do
    Application.get_env(:philomena, :avatar_url_root) <> "/" <> user.avatar
  end
end
