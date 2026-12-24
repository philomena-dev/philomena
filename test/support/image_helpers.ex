defmodule Philomena.ImageHelpers do
  @moduledoc """
  Shared setup and database checks for the image context tests.
  """

  import Ecto.Query
  import Philomena.AttributionFixtures
  import Philomena.CommentsFixtures
  import Philomena.FiltersFixtures
  import Philomena.ImagesFixtures
  import Philomena.UsersFixtures

  alias Philomena.Images
  alias Philomena.Images.Image
  alias Philomena.ModerationLogs.ModerationLog
  alias Philomena.Notifications
  alias Philomena.Notifications.ImageCommentNotification
  alias Philomena.Notifications.ImageMergeNotification
  alias Philomena.Repo

  def image_tag_names(image) do
    Image
    |> Repo.get(image.id)
    |> Repo.preload(:tags)
    |> Map.fetch!(:tags)
    |> Enum.map(& &1.name)
  end

  def source_urls(image) do
    image
    |> Repo.preload(:sources, force: true)
    |> Map.fetch!(:sources)
    |> Enum.map(& &1.source)
  end

  def tag_attrs(old_tag_input, tag_input) do
    %{"old_tag_input" => old_tag_input, "tag_input" => tag_input}
  end

  def force_filter(user, attrs) do
    filter =
      system_filter_fixture()
      |> Ecto.Changeset.change(attrs)
      |> Repo.update!()

    user =
      user
      |> Ecto.Changeset.change(forced_filter_id: filter.id)
      |> Repo.update!()

    {user, filter}
  end

  def hidden_image_fixture(reason \\ "Original reason") do
    image = image_with_unique_tag_fixture()
    moderator = moderator_user_fixture()

    {:ok, hidden} =
      Images.create_image_hide(actor(moderator), image.id, %{"deletion_reason" => reason})

    Repo.delete_all(from log in ModerationLog, where: log.user_id == ^moderator.id)

    hidden
  end

  def comment_notification?(image, user) do
    Repo.exists?(
      from n in ImageCommentNotification,
        where: n.image_id == ^image.id and n.user_id == ^user.id
    )
  end

  def merge_notification?(image, user) do
    Repo.exists?(
      from n in ImageMergeNotification,
        where: n.target_id == ^image.id and n.user_id == ^user.id
    )
  end

  # Arranges a real unread image comment notification for `user`: subscribe the
  # user to the image, then have another user comment so a notification lands.
  def arrange_comment_notification(image, user) do
    author = confirmed_user_fixture()
    {:ok, _} = Images.create_subscription(image, user)
    comment = comment_fixture(image, author)
    {:ok, _} = Notifications.broadcast_image_comment(author, image, comment)
    :ok
  end
end
