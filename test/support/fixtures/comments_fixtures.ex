defmodule Philomena.CommentsFixtures do
  @moduledoc """
  This module defines test helpers for creating
  entities via the `Philomena.Comments` context.
  """

  import Ecto.Query
  import ExUnit.Assertions, only: [refute: 1]
  import Philomena.AttributionFixtures
  import Philomena.UsersFixtures

  alias Philomena.Comments
  alias Philomena.ModerationLogs.ModerationLog
  alias Philomena.Repo

  @doc """
  Creates a comment on `image`, authored by `user` (anonymous attribution
  when `nil`).
  """
  def comment_fixture(image, user \\ nil, attrs \\ %{}) do
    attrs = Enum.into(attrs, %{"body" => "Test comment body"})

    {:ok, comment} = Comments.create_comment(actor(user, ip: random_ip()), image.id, attrs)

    comment
  end

  @doc "Creates a withheld comment and returns it with its author."
  def unapproved_comment_fixture(image) do
    Philomena.RulesFixtures.approval_rule_fixture()
    author = confirmed_user_fixture()

    comment =
      comment_fixture(image, author, %{"body" => "check this out https://spam.example/"})

    refute comment.approved
    {comment, author}
  end

  # A visible comment authored by a fresh user, ready to be destroyed.
  def visible_comment(image) do
    comment_fixture(image, confirmed_user_fixture(), %{
      "body" => "Rule-breaking comment"
    })
  end

  @doc "Hides a comment and removes the moderation log created by the fixture."
  def already_hidden_comment(image) do
    moderator = moderator_user_fixture()

    {:ok, hidden} =
      Comments.create_comment_hide(
        actor(moderator),
        image.id,
        visible_comment(image).id,
        %{"deletion_reason" => "Spam"}
      )

    Repo.delete_all(from log in ModerationLog, where: log.user_id == ^moderator.id)

    hidden
  end
end
