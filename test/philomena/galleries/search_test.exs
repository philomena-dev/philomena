defmodule Philomena.Galleries.SearchTest do
  use Philomena.DataCase, async: false

  @moduletag :search

  import Philomena.AttributionFixtures
  import Philomena.GalleriesFixtures
  import Philomena.ImagesFixtures
  import Philomena.UsersFixtures
  import Philomena.ReportsFixtures

  alias Philomena.Galleries
  alias Philomena.Galleries.Gallery
  alias Philomena.Galleries.GalleryPage
  alias Philomena.Images.Image
  alias Philomena.Reports.Report
  alias PhilomenaQuery.Search
  alias PhilomenaQuery.SearchHelpers

  @pagination %{page_number: 1, page_size: 25}

  setup do
    Search.clear_index!(Gallery)
    Search.clear_index!(Image)
    :ok
  end

  describe "delete_gallery/2" do
    test "the owner deletes their gallery" do
      user = confirmed_user_fixture()
      gallery = gallery_fixture(user)

      assert {:ok, %Gallery{} = deleted} = Galleries.delete_gallery(actor(user), "#{gallery.id}")
      assert deleted.id == gallery.id
      assert Repo.reload(gallery) == nil
    end
  end

  describe "sequential gallery erasure" do
    test "deletes all owned galleries and closes their reports" do
      user = confirmed_user_fixture()
      gallery = gallery_fixture(user)
      other_gallery = gallery_fixture(user)
      report = report_fixture(gallery_id: gallery.id)
      admin = admin_user_fixture()

      assert report.open
      assert report.gallery_id == gallery.id

      assert {:ok, _deleted} = Galleries.delete_gallery(actor(admin), gallery.id)
      assert {:ok, _deleted} = Galleries.delete_gallery(actor(admin), other_gallery.id)

      closed = Repo.get!(Report, report.id)
      refute closed.open
      assert closed.state == "closed"
      assert closed.admin_id == admin.id
      # The FK is nilified by the database, orphaning the report as audit trail.
      assert closed.gallery_id == nil
      assert Enum.all?(Report.target_columns(), &is_nil(Map.get(closed, &1)))

      refute Repo.get(Philomena.Galleries.Gallery, gallery.id)
      refute Repo.get(Philomena.Galleries.Gallery, other_gallery.id)
    end
  end

  describe "show_gallery/2" do
    test "the owner's scope gets a gallery page containing the gallery's image" do
      user = confirmed_user_fixture()
      gallery = gallery_fixture(user)
      image = image_fixture()

      gallery_image_fixture(gallery, image)
      SearchHelpers.reindex_all!(Image)

      assert {:ok, %GalleryPage{} = page} =
               Galleries.show_gallery(actor(user), image_search_scope(), "#{gallery.id}")

      assert page.gallery.id == gallery.id
      # The images page carries {image, hit} tuples, not bare image structs.
      assert image.id in Enum.map(page.images, fn {img, _hit} -> img.id end)
      assert is_boolean(page.watching)
      assert is_boolean(page.gallery_prev)
      assert is_boolean(page.gallery_next)
      assert is_list(page.interactions)
    end

    test "the images flanking a page are the ones just before and after it" do
      user = confirmed_user_fixture()
      gallery = gallery_fixture(user)

      for image <- [image_fixture(), image_fixture(), image_fixture()] do
        gallery_image_fixture(gallery, image)
      end

      SearchHelpers.reindex_all!(Image)

      page_ids = fn page_number ->
        page_scope = image_search_scope(pagination: %{page_number: page_number, page_size: 1})
        {:ok, page} = Galleries.show_gallery(actor(user), page_scope, "#{gallery.id}")
        {page, Enum.map(page.images, fn {image, _hit} -> image.id end)}
      end

      {_page, [first]} = page_ids.(1)
      {middle_page, [middle]} = page_ids.(2)
      {_page, [last]} = page_ids.(3)

      assert Enum.map(middle_page.gallery_images, fn {image, _hit} -> image.id end) ==
               [first, middle, last]
    end

    test "an anonymous viewer sees an empty gallery's page" do
      gallery = gallery_fixture(confirmed_user_fixture())
      SearchHelpers.reindex_all!(Image)

      assert {:ok, %GalleryPage{} = page} =
               Galleries.show_gallery(actor(), image_search_scope(), "#{gallery.id}")

      assert page.gallery.id == gallery.id
      assert Enum.empty?(page.images)
    end
  end

  describe "list_galleries/3" do
    test "a title filter finds a matching gallery and excludes others" do
      user = confirmed_user_fixture()
      wanted = gallery_fixture(user, title: "Test Wanted Gallery")
      other = gallery_fixture(user, title: "Test Unrelated Gallery")
      SearchHelpers.reindex_all!(Gallery)

      assert {:ok, page, _changeset} =
               Galleries.list_galleries(
                 actor(),
                 %{"title" => "wanted"},
                 @pagination
               )

      ids = Enum.map(page.entries, & &1.id)
      assert wanted.id in ids
      refute other.id in ids
    end

    test "no filter returns the gallery with its thumbnail preloaded" do
      user = confirmed_user_fixture()
      gallery = gallery_fixture(user)
      SearchHelpers.reindex_all!(Gallery)

      assert {:ok, page, _changeset} = Galleries.list_galleries(actor(), %{}, @pagination)

      assert [%Gallery{} = loaded] = Enum.filter(page.entries, &(&1.id == gallery.id))
      # The thumbnail association is loaded, not left as a lazy placeholder.
      refute match?(%Ecto.Association.NotLoaded{}, loaded.thumbnail)
    end

    test "membership changes are reflected when the gallery worker reindexes" do
      user = confirmed_user_fixture()
      gallery = gallery_fixture(user)
      image = image_fixture()
      gallery_image_fixture(gallery, image)

      assert :ok = Galleries.perform_reindex(:id, [gallery.id])
      :ok = Search.refresh_index!(Gallery)

      params = %{"include_image" => to_string(image.id)}
      assert {:ok, page, _changeset} = Galleries.list_galleries(actor(), params, @pagination)
      assert Enum.any?(page.entries, &(&1.id == gallery.id))

      assert {:ok, _gallery} =
               Galleries.delete_gallery_image(actor(user), gallery.id, image.id)

      assert :ok = Galleries.perform_reindex(:id, [gallery.id])
      :ok = Search.refresh_index!(Gallery)
      assert {:ok, page, _changeset} = Galleries.list_galleries(actor(), params, @pagination)
      refute Enum.any?(page.entries, &(&1.id == gallery.id))
    end
  end

  describe "query_galleries/3" do
    test "finds galleries by thumbnail and spoiler warning" do
      user = confirmed_user_fixture()
      thumbnail = image_fixture()
      wanted = gallery_fixture(user, thumbnail_id: thumbnail.id, spoiler_warning: "grapefruit")
      _other = gallery_fixture(user)
      SearchHelpers.reindex_all!(Gallery)

      for query <- ["thumbnail_id:#{thumbnail.id}", "spoiler_warning:grapefruit"] do
        assert {:ok, %{entries: [%Gallery{id: id}]}} =
                 Galleries.query_galleries(actor(), query, @pagination)

        assert id == wanted.id
      end
    end
  end
end
