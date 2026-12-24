defmodule Philomena.Images.Navigation.InvalidTargetsTest do
  use Philomena.DataCase, async: true

  import Philomena.ImagesFixtures
  import Philomena.AttributionFixtures
  import Philomena.UsersFixtures

  alias Philomena.Images

  describe "list_image_navigation/2" do
    test "an unknown well-formed id is not found for an anonymous viewer" do
      # Missing image locators resolve to not-found before authorization.
      assert Images.list_image_navigation(
               actor(),
               image_search_scope(params: %{"rel" => "next"}),
               "2147483647"
             ) ==
               {:error, :not_found}
    end

    test "an unknown well-formed id is not found for an admin" do
      # Missing image locators resolve to not-found before authorization.
      admin = admin_user_fixture()
      scope = image_search_scope(params: %{"rel" => "next"})

      assert Images.list_image_navigation(actor(admin), scope, "2147483647") ==
               {:error, :not_found}
    end

    test "a non-castable id is not found" do
      assert Images.list_image_navigation(
               actor(),
               image_search_scope(params: %{"rel" => "next"}),
               "not-a-number"
             ) ==
               {:error, :not_found}
    end
  end

  describe "list_image_index_page/2" do
    test "an unknown well-formed id is not found for an anonymous viewer" do
      assert Images.list_image_index_page(actor(), image_search_scope(), "2147483647") ==
               {:error, :not_found}
    end

    test "a non-castable id is not found" do
      assert Images.list_image_index_page(actor(), image_search_scope(), "not-a-number") ==
               {:error, :not_found}
    end
  end

  describe "list_related_images/2" do
    test "an unknown well-formed id is not found for an anonymous viewer" do
      assert Images.list_related_images(actor(), image_search_scope(), "2147483647") ==
               {:error, :not_found}
    end

    test "an unknown well-formed id is not found for an admin" do
      assert Images.list_related_images(
               actor(admin_user_fixture()),
               image_search_scope(),
               "2147483647"
             ) ==
               {:error, :not_found}
    end

    test "a non-castable id is not found" do
      assert Images.list_related_images(actor(), image_search_scope(), "not-a-number") ==
               {:error, :not_found}
    end
  end
end
