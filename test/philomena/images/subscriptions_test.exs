defmodule Philomena.Images.SubscriptionsTest do
  use Philomena.DataCase, async: true

  import Philomena.ImageHelpers
  import Philomena.ImagesFixtures
  import Philomena.UsersFixtures
  import Philomena.AttributionFixtures

  alias Philomena.Images
  alias Philomena.Notifications

  @ban actor_ban()

  # Arranges a real unread image merge notification for `user`: subscribe the
  # user to the source image, then broadcast its merge into the target.
  defp arrange_merge_notification(image, user) do
    source = image_with_unique_tag_fixture()
    {:ok, _} = Images.create_subscription(source, user)
    {:ok, _} = Notifications.broadcast_image_merge(image, source)
    :ok
  end

  describe "create_image_read/2" do
    test "clears the actor's image comment notification and returns the image" do
      user = confirmed_user_fixture()
      image = image_with_unique_tag_fixture()
      arrange_comment_notification(image, user)
      assert comment_notification?(image, user)

      assert {:ok, marked} = Images.create_image_read(actor(user), to_string(image.id))
      assert marked.id == image.id
      refute comment_notification?(image, user)
    end

    test "clears the actor's image merge notification and returns the image" do
      user = confirmed_user_fixture()
      image = image_with_unique_tag_fixture()
      arrange_merge_notification(image, user)
      assert merge_notification?(image, user)

      assert {:ok, marked} = Images.create_image_read(actor(user), to_string(image.id))
      assert marked.id == image.id
      refute merge_notification?(image, user)
    end

    test "clears both comment and merge notifications at once" do
      user = confirmed_user_fixture()
      image = image_with_unique_tag_fixture()
      arrange_comment_notification(image, user)
      arrange_merge_notification(image, user)
      assert comment_notification?(image, user)
      assert merge_notification?(image, user)

      assert {:ok, marked} = Images.create_image_read(actor(user), to_string(image.id))
      assert marked.id == image.id
      refute comment_notification?(image, user)
      refute merge_notification?(image, user)
    end

    test "clears only the actor's notifications, leaving another user's intact" do
      # clear_image_notification filters on the actor's user_id, so a second
      # subscriber's notification for the same image is untouched.
      user = confirmed_user_fixture()
      other = confirmed_user_fixture()
      image = image_with_unique_tag_fixture()
      arrange_comment_notification(image, user)
      arrange_comment_notification(image, other)
      assert comment_notification?(image, user)
      assert comment_notification?(image, other)

      assert {:ok, _} = Images.create_image_read(actor(user), to_string(image.id))
      refute comment_notification?(image, user)
      assert comment_notification?(image, other)
    end

    test "succeeds with no notifications to clear" do
      user = confirmed_user_fixture()
      image = image_with_unique_tag_fixture()
      refute comment_notification?(image, user)
      refute merge_notification?(image, user)

      assert {:ok, marked} = Images.create_image_read(actor(user), to_string(image.id))
      assert marked.id == image.id
    end

    test "accepts an integer id" do
      user = confirmed_user_fixture()
      image = image_with_unique_tag_fixture()

      assert {:ok, marked} = Images.create_image_read(actor(user), image.id)
      assert marked.id == image.id
    end

    test "an unknown well-formed id is not found" do
      user = confirmed_user_fixture()

      assert Images.create_image_read(actor(user), "2147483647") == {:error, :not_found}
    end

    test "a non-castable id is not found" do
      user = confirmed_user_fixture()

      assert Images.create_image_read(actor(user), "not-a-number") == {:error, :not_found}
    end

    test "an out-of-range id is not found" do
      # IntegerId.parse rejects a value the integer column could not hold before
      # the row is ever queried, so it is a plain not found rather than a crash.
      user = confirmed_user_fixture()

      assert Images.create_image_read(actor(user), "99999999999999999999") == {:error, :not_found}
    end
  end

  describe "create_image_subscription/2" do
    test "a regular user subscribes to a visible image and the row is created" do
      # The :show authorization admits a regular user on a visible image, so
      # subscribing is not staff-gated.
      user = confirmed_user_fixture()
      image = image_with_unique_tag_fixture()

      assert {:ok, subscribed} =
               Images.create_image_subscription(actor(user), to_string(image.id))

      assert subscribed.id == image.id
      assert Images.subscribed?(image, user)

      assert_enqueued(
        worker: Philomena.Workers.IndexJob,
        args: %{module: "Images", column: "id", condition: [image.id]}
      )
    end

    test "a moderator subscribes to a visible image" do
      moderator = moderator_user_fixture()
      image = image_with_unique_tag_fixture()

      assert {:ok, _} = Images.create_image_subscription(actor(moderator), to_string(image.id))
      assert Images.subscribed?(image, moderator)
    end

    test "subscribing twice is idempotent and stays subscribed" do
      # create_subscription inserts with on_conflict: :nothing, so a repeat is a
      # successful no-op rather than a changeset error.
      user = confirmed_user_fixture()
      image = image_with_unique_tag_fixture()

      assert {:ok, _} = Images.create_image_subscription(actor(user), to_string(image.id))
      assert {:ok, _} = Images.create_image_subscription(actor(user), to_string(image.id))
      assert Images.subscribed?(image, user)
    end

    test "a banned actor can subscribe" do
      user = confirmed_user_fixture()
      image = image_with_unique_tag_fixture()

      assert {:ok, _} =
               Images.create_image_subscription(actor(user, ban: @ban), to_string(image.id))

      assert Images.subscribed?(image, user)
    end

    test "accepts an integer id" do
      user = confirmed_user_fixture()
      image = image_with_unique_tag_fixture()

      assert {:ok, subscribed} = Images.create_image_subscription(actor(user), image.id)
      assert subscribed.id == image.id
    end

    test "an unknown well-formed id is not found for an anonymous actor" do
      # Missing image locators resolve to not-found before authorization.
      assert Images.create_image_subscription(actor(), "2147483647") == {:error, :not_found}
    end

    test "an unknown well-formed id is not found for a regular user" do
      assert Images.create_image_subscription(actor(confirmed_user_fixture()), "2147483647") ==
               {:error, :not_found}
    end

    test "an unknown well-formed id is not found for a moderator" do
      assert Images.create_image_subscription(actor(moderator_user_fixture()), "2147483647") ==
               {:error, :not_found}
    end

    test "an unknown well-formed id is not found for an admin" do
      # Missing image locators resolve to not-found before authorization.
      assert Images.create_image_subscription(actor(admin_user_fixture()), "2147483647") ==
               {:error, :not_found}
    end

    test "a non-castable id is not found" do
      assert Images.create_image_subscription(actor(confirmed_user_fixture()), "not-a-number") ==
               {:error, :not_found}
    end

    test "an out-of-range id is not found" do
      # IntegerId.parse rejects a value the integer column could not hold before
      # the row is ever queried, ahead of any authorization.
      assert Images.create_image_subscription(
               actor(confirmed_user_fixture()),
               "99999999999999999999"
             ) ==
               {:error, :not_found}
    end
  end

  describe "delete_image_subscription/2" do
    test "a regular user unsubscribes from a visible image and the row is removed" do
      user = confirmed_user_fixture()
      image = image_with_unique_tag_fixture()
      {:ok, _} = Images.create_subscription(image, user)
      assert Images.subscribed?(image, user)

      assert {:ok, unsubscribed} =
               Images.delete_image_subscription(actor(user), to_string(image.id))

      assert unsubscribed.id == image.id
      refute Images.subscribed?(image, user)

      assert_enqueued(
        worker: Philomena.Workers.IndexJob,
        args: %{module: "Images", column: "id", condition: [image.id]}
      )
    end

    test "unsubscribing with no existing subscription still succeeds" do
      # delete_subscription runs an unconditional delete and hard-matches {:ok, _},
      # so the absence of a row is not an error.
      user = confirmed_user_fixture()
      image = image_with_unique_tag_fixture()
      refute Images.subscribed?(image, user)

      assert {:ok, unsubscribed} =
               Images.delete_image_subscription(actor(user), to_string(image.id))

      assert unsubscribed.id == image.id
      refute Images.subscribed?(image, user)
    end

    test "a banned actor can unsubscribe" do
      user = confirmed_user_fixture()
      image = image_with_unique_tag_fixture()
      {:ok, _} = Images.create_subscription(image, user)

      assert {:ok, _} =
               Images.delete_image_subscription(actor(user, ban: @ban), to_string(image.id))

      refute Images.subscribed?(image, user)
    end

    test "accepts an integer id" do
      user = confirmed_user_fixture()
      image = image_with_unique_tag_fixture()
      {:ok, _} = Images.create_subscription(image, user)

      assert {:ok, unsubscribed} = Images.delete_image_subscription(actor(user), image.id)
      assert unsubscribed.id == image.id
      refute Images.subscribed?(image, user)
    end

    test "an unknown well-formed id is not found for an anonymous actor" do
      assert Images.delete_image_subscription(actor(), "2147483647") == {:error, :not_found}
    end

    test "an unknown well-formed id is not found for a regular user" do
      assert Images.delete_image_subscription(actor(confirmed_user_fixture()), "2147483647") ==
               {:error, :not_found}
    end

    test "an unknown well-formed id is not found for a moderator" do
      assert Images.delete_image_subscription(actor(moderator_user_fixture()), "2147483647") ==
               {:error, :not_found}
    end

    test "an unknown well-formed id is not found for an admin" do
      assert Images.delete_image_subscription(actor(admin_user_fixture()), "2147483647") ==
               {:error, :not_found}
    end

    test "a non-castable id is not found" do
      assert Images.delete_image_subscription(actor(confirmed_user_fixture()), "not-a-number") ==
               {:error, :not_found}
    end

    test "an out-of-range id is not found" do
      assert Images.delete_image_subscription(
               actor(confirmed_user_fixture()),
               "99999999999999999999"
             ) ==
               {:error, :not_found}
    end
  end
end
