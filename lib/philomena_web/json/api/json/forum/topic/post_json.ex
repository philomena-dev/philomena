defmodule PhilomenaWeb.Api.Json.Forum.Topic.PostJSON do
  alias PhilomenaWeb.Api.Json.ForumJSON
  alias Philomena.Attribution.AnonymousName

  def index(%{posts: posts, total: total} = assigns) do
    %{
      posts: Enum.map(posts, fn p -> Map.merge(assigns, %{post: p}) |> post() end),
      total: total
    }
  end

  def show(%{post: post} = assigns) do
    %{post: Map.merge(assigns, %{post: post}) |> post()}
  end

  def firehose(%{post: post, topic: topic, forum: forum} = assigns) do
    %{
      post: Map.merge(assigns, %{post: post}) |> post(),
      topic: Map.merge(assigns, %{topic: topic}) |> PhilomenaWeb.Api.Json.Forum.TopicJSON.topic(),
      forum: Map.merge(assigns, %{forum: forum}) |> ForumJSON.forum()
    }
  end

  def post(%{post: %{topic: %{hidden_from_users: true}} = post}) do
    %{
      id: post.id,
      user_id: nil,
      author: nil,
      body: nil,
      created_at: nil,
      updated_at: nil,
      edited_at: nil,
      edit_reason: nil
    }
  end

  def post(%{post: %{hidden_from_users: true} = post}) do
    %{
      id: post.id,
      user_id: if(not post.anonymous, do: post.user_id),
      author: AnonymousName.name(post),
      avatar: PhilomenaWeb.UserAttributionHTML.avatar_url(post),
      body: nil,
      created_at: post.created_at,
      updated_at: post.updated_at,
      edited_at: nil,
      edit_reason: nil
    }
  end

  def post(%{post: post}) do
    %{
      id: post.id,
      user_id: if(not post.anonymous, do: post.user_id),
      author: AnonymousName.name(post),
      avatar: PhilomenaWeb.UserAttributionHTML.avatar_url(post),
      body: post.body,
      created_at: post.created_at,
      updated_at: post.updated_at,
      edited_at: post.edited_at,
      edit_reason: post.edit_reason
    }
  end
end
