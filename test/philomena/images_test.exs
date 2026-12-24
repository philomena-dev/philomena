defmodule Philomena.ImagesTest do
  use Philomena.DataCase, async: true

  import Philomena.ImageHelpers
  import Philomena.GalleriesFixtures
  import Philomena.ImagesFixtures
  import Philomena.UsersFixtures
  import Philomena.AttributionFixtures
  import Philomena.CommentsFixtures
  import Philomena.SourceChangesFixtures

  alias Philomena.Images
  alias Philomena.Images.Image
  alias Philomena.Images.ImagePage

  @ban actor_ban()

  # Records one tag change against `image` (adding two tags), returning the
  # image. Produces a single tag_changes row carrying two tag_change_tags.
  defp record_tag_change(image) do
    user = confirmed_user_fixture()
    reset_tag_change_limits()

    {:ok, _} =
      Images.update_image_tags(
        actor(user),
        to_string(image.id),
        tag_attrs("safe", "safe, alpha, beta")
      )

    image
  end

  describe "list_images_by_ids/1" do
    test "loads matching images with rich-text representation associations" do
      image = image_fixture(tags: "safe", sources: ["https://example.com/source"])

      assert [loaded] = Images.list_images_by_ids([image.id, 2_147_483_647])
      assert loaded.id == image.id
      assert Ecto.assoc_loaded?(loaded.sources)
      assert Ecto.assoc_loaded?(loaded.tags)
      assert Enum.all?(loaded.tags, &Ecto.assoc_loaded?(&1.aliases))
    end
  end

  describe "show_image/2" do
    test "an anonymous viewer loads a visible image with zero change counts" do
      image = image_fixture()

      assert {:ok, loaded} = Images.show_image(actor(), to_string(image.id))
      assert loaded.id == image.id
      assert loaded.tag_change_count == 0
      assert loaded.tag_change_tag_count == 0
      assert loaded.source_change_count == 0
    end

    test "the change counts reflect recorded tag and source changes" do
      image = image_fixture()
      record_tag_change(image)
      source_change_fixture(image)
      source_change_fixture(image)

      assert {:ok, loaded} = Images.show_image(actor(), to_string(image.id))
      assert loaded.tag_change_count == 1
      assert loaded.tag_change_tag_count == 2
      assert loaded.source_change_count == 2
    end

    test "the show preloads are populated on the loaded image" do
      image = image_fixture(sources: ["https://example.com/a"])

      assert {:ok, loaded} = Images.show_image(actor(), to_string(image.id))
      assert Ecto.assoc_loaded?(loaded.tags)
      assert Ecto.assoc_loaded?(loaded.sources)
      assert Ecto.assoc_loaded?(loaded.locked_tags)
    end

    test "accepts an integer id" do
      image = image_fixture()

      assert {:ok, loaded} = Images.show_image(actor(), image.id)
      assert loaded.id == image.id
    end

    test "a hidden image is returned to an anonymous viewer" do
      image = image_fixture(hidden_from_users: true)

      assert {:ok, %Image{}} = Images.show_image(actor(), to_string(image.id))
    end

    test "a hidden duplicate is redirected for an anonymous viewer" do
      # A merged image is hidden from users; a viewer who cannot :show the
      # hidden image is redirected to its duplicate rather than shown the notice.
      original = image_fixture()
      duplicate = image_fixture(duplicate_id: original.id, hidden_from_users: true)

      assert {:duplicate_of, target_id} =
               Images.show_image(actor(), to_string(duplicate.id))

      assert target_id == original.id
    end

    test "a non-hidden duplicate is shown to an anonymous viewer" do
      # The duplicate branch only fires when the viewer cannot :show the image;
      # a duplicate that is not hidden is still viewable, so it loads normally.
      original = image_fixture()
      duplicate = image_fixture(duplicate_id: original.id)

      assert {:ok, loaded} = Images.show_image(actor(), to_string(duplicate.id))

      assert loaded.id == duplicate.id
    end

    test "a hidden duplicate loads normally for a moderator who can show it" do
      moderator = moderator_user_fixture()
      original = image_fixture()
      duplicate = image_fixture(duplicate_id: original.id, hidden_from_users: true)

      assert {:ok, loaded} =
               Images.show_image(actor(moderator), to_string(duplicate.id))

      assert loaded.id == duplicate.id
    end

    test "an unknown well-formed id is not found for an anonymous viewer" do
      # Missing images are resolved before the viewer's :show permission.
      assert Images.show_image(actor(), "2147483647") == {:error, :not_found}
    end

    test "an unknown well-formed id is not found for an admin" do
      assert Images.show_image(actor(admin_user_fixture()), "2147483647") ==
               {:error, :not_found}
    end

    test "a non-castable id is not found" do
      assert Images.show_image(actor(), "not-a-number") == {:error, :not_found}
    end

    test "an out-of-range id is not found" do
      assert Images.show_image(actor(), "99999999999999999999") == {:error, :not_found}
    end
  end

  describe "show_image_page/3" do
    test "assembles the page struct for a signed-in viewer" do
      user = confirmed_user_fixture()
      image = image_fixture()

      page = Images.show_image_page(actor(user), image, page: 1, page_size: 25)

      assert %ImagePage{} = page
      assert page.image.id == image.id
      assert %Scrivener.Page{} = page.comments
      assert is_boolean(page.watching)
      assert is_list(page.user_galleries)
      assert is_list(page.interactions)
      assert %Ecto.Changeset{} = page.comment_changeset
      assert %Ecto.Changeset{} = page.tag_changeset
      assert %Ecto.Changeset{} = page.source_changeset
      refute page.description_changeset
      refute page.hide_changeset
      refute page.file_changeset
      refute page.feature_changeset
      refute page.repair_changeset
      refute page.hash_changeset
      refute page.uploader_changeset
    end

    test "assembles the page struct for an anonymous viewer" do
      image = image_fixture()

      page = Images.show_image_page(actor(), image, page: 1, page_size: 25)

      assert %ImagePage{} = page
      refute page.watching
      assert page.user_galleries == []
      assert page.interactions == []
      refute page.can_interact
    end

    test "a viewer whose first request has no fingerprint still gets write controls" do
      image = image_fixture()

      page =
        Images.show_image_page(actor(moderator_user_fixture(), fingerprint: nil), image,
          page: 1,
          page_size: 25
        )

      assert page.can_interact
      assert %Ecto.Changeset{} = page.comment_changeset
      assert %Ecto.Changeset{} = page.tag_changeset
      assert %Ecto.Changeset{} = page.hide_changeset
    end

    test "a banned viewer gets no write controls or mutation changesets" do
      user = confirmed_user_fixture()
      image = image_fixture()

      page = Images.show_image_page(actor(user, ban: @ban), image, page: 1, page_size: 25)

      refute page.can_interact
      assert page.interactions == []
      assert page.comment_changeset == nil
      assert page.description_changeset == nil
      assert page.tag_changeset == nil
      assert page.source_changeset == nil
      assert page.file_changeset == nil
      assert page.hide_changeset == nil
      assert page.feature_changeset == nil
      assert page.repair_changeset == nil
      assert page.hash_changeset == nil
      assert page.uploader_changeset == nil
    end

    test "a forced-filtered image gets no write controls or mutation changesets" do
      image = image_fixture()

      {user, _filter} =
        force_filter(confirmed_user_fixture(), hidden_complex_str: "id:#{image.id}")

      page = Images.show_image_page(actor(user), image, page: 1, page_size: 25)

      refute page.can_interact
      assert page.interactions == []
      assert page.comment_changeset == nil
      assert page.description_changeset == nil
      assert page.tag_changeset == nil
      assert page.source_changeset == nil
      assert page.file_changeset == nil
      assert page.hide_changeset == nil
      assert page.feature_changeset == nil
      assert page.repair_changeset == nil
      assert page.hash_changeset == nil
      assert page.uploader_changeset == nil
    end

    test "a hidden image gets no interaction controls even for a moderator" do
      moderator = moderator_user_fixture()
      image = image_fixture(hidden_from_users: true)

      page = Images.show_image_page(actor(moderator), image, page: 1, page_size: 25)

      refute page.can_interact
      assert page.interactions == []
      assert page.comment_changeset == nil
      assert %Ecto.Changeset{} = page.description_changeset
      assert %Ecto.Changeset{} = page.tag_changeset
      assert %Ecto.Changeset{} = page.source_changeset
      assert %Ecto.Changeset{} = page.file_changeset
      assert %Ecto.Changeset{} = page.hide_changeset
      assert %Ecto.Changeset{} = page.feature_changeset
      assert %Ecto.Changeset{} = page.repair_changeset
      assert %Ecto.Changeset{} = page.hash_changeset
      assert %Ecto.Changeset{} = page.uploader_changeset
    end

    test "an image uploader can edit the description" do
      uploader = confirmed_user_fixture()
      image = image_fixture(user_id: uploader.id)

      page = Images.show_image_page(actor(uploader), image, page: 1, page_size: 25)

      assert %Ecto.Changeset{} = page.description_changeset
      assert %Ecto.Changeset{} = page.tag_changeset
      assert %Ecto.Changeset{} = page.source_changeset
      refute page.hide_changeset
    end

    test "staff gets changesets for image management actions" do
      staff = moderator_user_fixture()
      image = image_fixture()

      page = Images.show_image_page(actor(staff), image, page: 1, page_size: 25)

      assert %Ecto.Changeset{} = page.description_changeset
      assert %Ecto.Changeset{} = page.tag_changeset
      assert %Ecto.Changeset{} = page.source_changeset
      assert %Ecto.Changeset{} = page.file_changeset
      assert %Ecto.Changeset{} = page.hide_changeset
      assert %Ecto.Changeset{} = page.feature_changeset
      assert %Ecto.Changeset{} = page.repair_changeset
      assert %Ecto.Changeset{} = page.hash_changeset
      assert %Ecto.Changeset{} = page.uploader_changeset
    end

    test "watching is true once the viewer is subscribed" do
      user = confirmed_user_fixture()
      image = image_fixture()
      {:ok, _} = Images.create_subscription(image, user)

      page = Images.show_image_page(actor(user), image, page: 1, page_size: 25)

      assert page.watching
    end

    test "user_galleries pairs each of the viewer's galleries with image membership" do
      user = confirmed_user_fixture()
      image = image_fixture()
      containing = gallery_fixture(user)
      empty = gallery_fixture(user)
      gallery_image_fixture(containing, image)

      page = Images.show_image_page(actor(user), image, page: 1, page_size: 25)

      memberships =
        Map.new(page.user_galleries, fn {gallery, member?} -> {gallery.id, member?} end)

      assert memberships[containing.id] == true
      assert memberships[empty.id] == false
    end

    test "loading the page clears the viewer's image notification" do
      user = confirmed_user_fixture()
      image = image_fixture()
      arrange_comment_notification(image, user)
      assert comment_notification?(image, user)

      Images.show_image_page(actor(user), image, page: 1, page_size: 25)

      refute comment_notification?(image, user)
    end

    test "an oldest-first jump-to-last viewer lands on the final comment page" do
      user = confirmed_user_fixture()

      settings =
        user.settings
        |> Ecto.Changeset.change(comments_newest_first: false, comments_always_jump_to_last: true)
        |> Repo.update!()

      user = %{user | settings: settings}
      image = image_fixture()
      for _ <- 1..3, do: comment_fixture(image, confirmed_user_fixture())

      page = Images.show_image_page(actor(user), image, page: 1, page_size: 2)

      # Three comments over a page size of two put the newest on the second page.
      assert page.comments.page_number == 2
    end

    test "a viewer without the jump preference stays on the requested page" do
      user = confirmed_user_fixture()
      image = image_fixture()
      for _ <- 1..3, do: comment_fixture(image, confirmed_user_fixture())

      page = Images.show_image_page(actor(user), image, page: 1, page_size: 2)

      assert page.comments.page_number == 1
    end
  end

  describe "show_image_comparison/2" do
    test "returns the comparison only when both images are visible" do
      source = image_fixture()
      target = image_fixture()

      assert {:ok, {loaded_source, loaded_target}} =
               Images.show_image_comparison(actor(), source.id, target.id)

      assert loaded_source.id == source.id
      assert loaded_target.id == target.id

      target = hidden_image_fixture()

      assert Images.show_image_comparison(actor(), source.id, target.id) ==
               {:error, :unauthorized}

      assert {:ok, _loaded} =
               Images.show_image_comparison(
                 actor(moderator_user_fixture()),
                 source.id,
                 target.id
               )
    end

    test "normalizes malformed and missing IDs before authorization" do
      for viewer <- [actor(), actor(confirmed_user_fixture()), actor(moderator_user_fixture())],
          id <- ["not-an-id", "2147483647", "99999999999999999999"] do
        assert Images.show_image_comparison(viewer, id, id) == {:error, :not_found}
      end
    end
  end

  describe "query_images/1" do
    test "a malformed query returns the compiler error tuple" do
      assert {:error, msg} =
               Images.query_images(actor(), image_search_scope(params: %{"q" => "width.gte:abc"}))

      assert is_binary(msg)
    end
  end
end
