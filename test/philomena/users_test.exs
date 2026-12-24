defmodule Philomena.UsersTest do
  use Philomena.DataCase, async: true

  import Philomena.UsersFixtures
  import Philomena.AttributionFixtures

  alias Philomena.Users
  alias Philomena.Users.{Settings, User, UserToken}

  # A syntactically valid watch query: `count` tag terms joined with `||`.
  defp watch_query(count) do
    Enum.map_join(1..count, " || ", &"watched_term_#{&1}")
  end

  # A valid watch query longer than the 10,000-byte settings cap.
  defp over_cap_watch_query do
    query = watch_query(700)
    true = byte_size(query) > 10_000
    query
  end

  describe "get_user_by_email/1" do
    test "does not return the user if the email does not exist" do
      refute Users.get_user_by_email("unknown@example.com")
    end

    test "returns the user if the email exists" do
      %{id: id} = user = user_fixture()
      assert %User{id: ^id} = Users.get_user_by_email(user.email)
    end
  end

  describe "fetch_user_by_email_and_password/3" do
    test "does not return the user if the email does not exist" do
      assert Users.fetch_user_by_email_and_password("unknown@example.com", "hello world!", & &1) ==
               {:error, :not_found}
    end

    test "does not return the user if the password is not valid" do
      user = user_fixture()

      assert Users.fetch_user_by_email_and_password(user.email, "invalid", & &1) ==
               {:error, :not_found}

      user = Users.fetch_user_for_worker!(user.id)
      assert user.failed_attempts == 1
    end

    test "sends lock email if too many attempts to sign in are made" do
      user = user_fixture()

      Enum.map(1..10, fn _ ->
        assert Users.fetch_user_by_email_and_password(user.email, "invalid", & &1) ==
                 {:error, :not_found}
      end)

      user = Users.fetch_user_for_worker!(user.id)

      token =
        extract_user_token(fn url ->
          Users.deliver_user_unlock_instructions(user, url)
        end)

      {:ok, token} = Base.url_decode64(token, padding: false)
      assert user_token = Repo.get_by(UserToken, token: :crypto.hash(:sha256, token))
      assert user_token.user_id == user.id
      assert user_token.sent_to == user.email
      assert user_token.context == "unlock"
      assert user.failed_attempts == 10
      refute is_nil(user.locked_at)
    end

    test "denies access to account if locked" do
      user = user_fixture()

      Enum.map(1..10, fn _ ->
        assert Users.fetch_user_by_email_and_password(user.email, "invalid", & &1) ==
                 {:error, :not_found}
      end)

      assert Users.fetch_user_by_email_and_password(user.email, valid_user_password(), & &1) ==
               {:error, :not_found}
    end

    test "returns the user if the email and password are valid" do
      %{id: id} = user = confirmed_user_fixture()

      assert {:ok, %User{id: ^id}} =
               Users.fetch_user_by_email_and_password(user.email, valid_user_password(), & &1)
    end
  end

  describe "inspect/2" do
    test "does not include password" do
      refute inspect(%User{password: "123456"}) =~ "password: \"123456\""
    end
  end

  describe "update_settings/2" do
    for field <- ~w(watched_images_query_str watched_images_exclude_str) do
      test "rejects a valid #{field} over 10,000 bytes and leaves it unchanged" do
        user = confirmed_user_fixture()
        field = unquote(field)
        query = over_cap_watch_query()
        before = Map.fetch!(Repo.get!(Settings, user.id), String.to_existing_atom(field))

        # The value compiles as a watch query, so length is its only fault.
        assert {:ok, _} =
                 Philomena.Images.Query.compile(query,
                   user: Repo.preload(user, :settings),
                   watch: true
                 )

        assert {:error, %Ecto.Changeset{} = changeset} =
                 Users.update_settings(actor(user), %{"settings" => %{field => query}})

        assert errors_on(changeset).settings == %{
                 String.to_existing_atom(field) => ["should be at most 10000 byte(s)"]
               }

        assert Map.fetch!(Repo.get!(Settings, user.id), String.to_existing_atom(field)) ==
                 before
      end
    end

    test "saves a valid watch query longer than 255 characters" do
      user = confirmed_user_fixture()

      query =
        "(safe || suggestive) AND score.gte:100 AND -" <>
          "(#{watch_query(20)}) AND created_at.gte:3 years ago"

      assert String.length(query) > 300
      assert byte_size(query) < 10_000

      assert {:ok, %User{}} =
               Users.update_settings(actor(user), %{
                 "settings" => %{
                   "watched_images_query_str" => query,
                   "watched_images_exclude_str" => query
                 }
               })

      settings = Repo.get!(Settings, user.id)
      assert settings.watched_images_query_str == query
      assert settings.watched_images_exclude_str == query
    end

    test "a stored over-cap query does not block resubmitting it with another change" do
      user = confirmed_user_fixture()
      query = over_cap_watch_query()

      {1, _} =
        Settings
        |> where(user_id: ^user.id)
        |> Repo.update_all(set: [watched_images_query_str: query])

      assert {:ok, %User{}} =
               Users.update_settings(actor(user), %{
                 "settings" => %{"images_per_page" => "30", "watched_images_query_str" => query}
               })

      settings = Repo.get!(Settings, user.id)
      assert settings.images_per_page == 30
      assert settings.watched_images_query_str == query
    end

    test "a stored over-cap query does not block a change that omits it" do
      user = confirmed_user_fixture()
      query = over_cap_watch_query()

      {1, _} =
        Settings
        |> where(user_id: ^user.id)
        |> Repo.update_all(set: [watched_images_exclude_str: query])

      assert {:ok, %User{}} =
               Users.update_settings(actor(user), %{"settings" => %{"images_per_page" => "30"}})

      settings = Repo.get!(Settings, user.id)
      assert settings.images_per_page == 30
      assert settings.watched_images_exclude_str == query
    end
  end
end
