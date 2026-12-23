defmodule Philomena.SourceChanges.SourceChange do
  use Ecto.Schema

  @type t :: %__MODULE__{}

  schema "source_changes" do
    belongs_to :user, Philomena.Users.User
    belongs_to :image, Philomena.Images.Image

    has_many :source_change_sources, Philomena.SourceChanges.SourceChangeSource,
      preload_order: [desc: :added, asc: :source_url]

    field :ip, EctoNetwork.INET
    field :fingerprint, :string

    timestamps(inserted_at: :created_at, updated_at: false, type: :utc_datetime)
  end
end
