defmodule Philomena.Repo.Migrations.CreateFileTemporaries do
  use Ecto.Migration

  def change do
    create table(:file_temporaries) do
      add :created_at, :"timestamp without time zone", null: false
      add :storage_key, :string, null: false
      add :state, :string, null: false
    end

    create index(:file_temporaries, [:storage_key], unique: true)
  end
end
