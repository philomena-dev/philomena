defmodule Philomena.PostsFixtures do
  @moduledoc """
  This module defines test helpers for creating
  entities via the `Philomena.Posts` context.
  """

  import Ecto.Query
  import ExUnit.Assertions, only: [refute: 1]
  import Philomena.AttributionFixtures
  import Philomena.UsersFixtures

  alias Philomena.ModerationLogs.ModerationLog
  alias Philomena.Repo
  alias Philomena.Posts

  @doc """
  Creates a reply post in `topic`, authored by `user` (anonymous
  attribution when `nil`).
  """
  def post_fixture(topic, user \\ nil, attrs \\ %{}) do
    attrs = Enum.into(attrs, %{"body" => "Test post body"})
    topic = Repo.preload(topic, :forum)

    {actor_user, attrs} =
      if user do
        {user, attrs}
      else
        {admin_user_fixture(), Map.put(attrs, "anonymous", "true")}
      end

    {:ok, post} =
      Posts.create_post(
        actor(actor_user, ip: random_ip()),
        topic.forum.short_name,
        topic.slug,
        attrs
      )

    post
  end

  @doc "Creates a withheld post and returns it with its author."
  def unapproved_post_fixture(topic) do
    Philomena.RulesFixtures.approval_rule_fixture()
    author = confirmed_user_fixture()

    post =
      post_fixture(topic, author, %{
        "body" => "check this out https://spam.example/"
      })

    refute post.approved
    {post, author}
  end

  # A visible reply authored by a fresh user, ready to be hidden.
  def visible_post(topic) do
    post_fixture(topic, confirmed_user_fixture(), %{"body" => "Rule-breaking post"})
  end

  @doc "Hides a post and removes the moderation log created by the fixture."
  def already_hidden_post(topic) do
    moderator = moderator_user_fixture()
    topic = Repo.preload(topic, :forum)

    {:ok, hidden} =
      Posts.create_post_hide(
        actor(moderator),
        topic.forum.short_name,
        topic.slug,
        visible_post(topic).id,
        %{"deletion_reason" => "Spam"}
      )

    Repo.delete_all(from log in ModerationLog, where: log.user_id == ^moderator.id)

    hidden
  end
end
