defmodule PhilomenaWeb.Api.Json.Forum.Topic.PostJSON do
  alias PhilomenaWeb.Api.Json.ForumJSON
  alias PhilomenaWeb.Api.Json.Forum.TopicJSON
  alias Philomena.Attribution.AnonymousName

  def index(%{posts: posts, total: total}) do
    %{
      posts: Enum.map(posts, &post(%{post: &1})),
      total: total
    }
  end

  def show(%{post: post}) do
    %{post: post(%{post: post})}
  end

  def firehose(%{post: post, topic: topic, forum: forum}) do
    %{
      post: post(%{post: post}),
      topic: TopicJSON.topic(%{topic: topic}),
      forum: ForumJSON.forum(%{forum: forum})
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
