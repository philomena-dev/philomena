defmodule Philomena.Repo.Migrations.ConvertAutocompleteToUploaded do
  use Ecto.Migration

  def change do
    rename table(:autocomplete), to: table(:autocomplete_old)

    create table(:autocomplete) do
      add :file, :string
      add :created_at, :"timestamp without time zone", null: false
    end
  end
end
