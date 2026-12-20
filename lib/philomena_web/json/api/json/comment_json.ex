defmodule PhilomenaWeb.Api.Json.CommentJSON do
  alias Philomena.Attribution.AnonymousName

  def index(%{comments: comments, total: total} = assigns) do
    %{
      comments: Enum.map(comments, fn c -> Map.merge(assigns, %{comment: c}) |> comment() end),
      total: total
    }
  end

  def show(%{comment: comment} = assigns) do
    %{comment: Map.merge(assigns, %{comment: comment}) |> comment()}
  end

  def comment(%{comment: %{destroyed_content: true}}) do
    nil
  end

  def comment(%{comment: %{image: %{hidden_from_users: true}} = comment}) do
    %{
      id: comment.id,
      image_id: comment.image_id,
      user_id: nil,
      author: nil,
      body: nil,
      created_at: nil,
      updated_at: nil,
      edited_at: nil,
      edit_reason: nil
    }
  end

  def comment(%{comment: %{hidden_from_users: true} = comment}) do
    %{
      id: comment.id,
      image_id: comment.image_id,
      user_id: if(not comment.anonymous, do: comment.user_id),
      author: AnonymousName.name(comment),
      avatar: PhilomenaWeb.UserAttributionHTML.avatar_url(comment),
      body: nil,
      created_at: comment.created_at,
      updated_at: comment.updated_at,
      edited_at: nil,
      edit_reason: nil
    }
  end

  def comment(%{comment: comment}) do
    %{
      id: comment.id,
      image_id: comment.image_id,
      user_id: if(not comment.anonymous, do: comment.user_id),
      author: AnonymousName.name(comment),
      avatar: PhilomenaWeb.UserAttributionHTML.avatar_url(comment),
      body: comment.body,
      created_at: comment.created_at,
      updated_at: comment.updated_at,
      edited_at: comment.edited_at,
      edit_reason: comment.edit_reason
    }
  end
end
