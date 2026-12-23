defmodule Philomena.SourceChangesFixtures do
  @moduledoc """
  Inserts attributed edits independently of the image's current sources.
  """

  import Philomena.UserIpsFixtures, only: [inet: 1]

  alias Philomena.Repo
  alias Philomena.SourceChanges.SourceChange
  alias Philomena.SourceChanges.SourceChangeSource

  @doc """
  Inserts an edit with the given IP, fingerprint and user ID. Pass a list
  of `{url, added}` pairs in `:sources` or a single `:source_url` and `:added`.
  """
  def source_change_fixture(image, attrs \\ %{}) do
    attrs =
      Enum.into(attrs, %{
        ip: "203.0.113.1",
        fingerprint: "c0ffee",
        source_url: "https://example.com/artwork",
        added: true,
        user_id: nil
      })

    sources = Map.get(attrs, :sources, [{attrs.source_url, attrs.added}])

    Repo.insert!(%SourceChange{
      image_id: image.id,
      user_id: attrs.user_id,
      ip: inet(attrs.ip),
      fingerprint: attrs.fingerprint,
      source_change_sources:
        for({url, added} <- sources, do: %SourceChangeSource{source_url: url, added: added})
    })
  end
end
