defmodule Philomena.Workers.UserUnvoteJobTest do
  use Philomena.DataCase, async: false
  use Patch

  import Philomena.AttributionFixtures
  import Philomena.ImagesFixtures
  import Philomena.UsersFixtures

  alias Philomena.ImageFaves.ImageFave
  alias Philomena.Images
  alias Philomena.ImageVotes.ImageVote
  alias Philomena.Workers.UserUnvoteJob
  alias Philomena.Users.UserDownvoteWipe

  test "the unvote worker removes all requested interactions and repairs counters" do
    patch(UserDownvoteWipe, :reindex, :ok)

    user = confirmed_user_fixture()
    downvoted = image_fixture()
    faved = image_fixture()

    assert {:ok, _image} = Images.create_image_vote(actor(user), downvoted.id, %{up: false})
    assert {:ok, _image} = Images.create_image_fave(actor(user), faved.id)

    assert :ok =
             UserUnvoteJob.perform(%Oban.Job{
               args: %{"user_id" => user.id, "votes_and_faves_too?" => true}
             })

    refute Repo.get_by(ImageVote, user_id: user.id, image_id: downvoted.id)
    refute Repo.get_by(ImageVote, user_id: user.id, image_id: faved.id)
    refute Repo.get_by(ImageFave, user_id: user.id, image_id: faved.id)

    assert %{score: 0, downvotes_count: 0} = Repo.reload!(downvoted)
    assert %{score: 0, upvotes_count: 0, faves_count: 0} = Repo.reload!(faved)
    assert %{image_votes_count: 0, image_faves_count: 0} = Repo.reload!(user)
  end
end
