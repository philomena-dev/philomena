defmodule PhilomenaWeb.Api.Json.ForumJSON do
  def index(%{forums: forums, total: total} = assigns) do
    %{
      forums: Enum.map(forums, fn f -> Map.merge(assigns, %{forum: f}) |> forum() end),
      total: total
    }
  end

  def show(%{forum: forum} = assigns) do
    %{forum: Map.merge(assigns, %{forum: forum}) |> forum()}
  end

  def forum(%{forum: %{access_level: "normal"} = forum}) do
    %{
      name: forum.name,
      short_name: forum.short_name,
      description: forum.description,
      topic_count: forum.topic_count,
      post_count: forum.post_count
    }
  end

  def forum(_assigns) do
    %{
      name: nil,
      short_name: nil,
      description: nil,
      topic_count: nil,
      post_count: nil
    }
  end
end
