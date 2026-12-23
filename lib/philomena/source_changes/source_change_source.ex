defmodule Philomena.SourceChanges.SourceChangeSource do
  @moduledoc """
  A URL assignment recorded by a source change.

  This is the row which associates each `SourceChanges.SourceChange` with a URL.
  """

  use Ecto.Schema

  @primary_key false
  schema "source_change_sources" do
    belongs_to :source_change, Philomena.SourceChanges.SourceChange, primary_key: true
    field :source_url, :string, primary_key: true

    field :added, :boolean
  end
end
