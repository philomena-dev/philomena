defmodule Philomena.Repo.Migrations.SourceChangesToBatches do
  use Ecto.Migration

  def up do
    create table(:source_change_sources, primary_key: false) do
      add :source_change_id,
          references(:source_changes, on_update: :update_all, on_delete: :delete_all),
          primary_key: true

      add :source_url, :string, primary_key: true
      add :added, :boolean, null: false
    end

    # Legacy edits have no batch ID. Only group identical timestamps and
    # attribution. A repeated URL must belong to a separate edit.
    execute("""
    WITH ranked AS (
      SELECT *, row_number() OVER (
        PARTITION BY image_id, created_at, user_id, ip, fingerprint, value ORDER BY id
      ) AS occurrence
      FROM source_changes
    )
    INSERT INTO source_change_sources (source_change_id, source_url, added)
    SELECT min(id) OVER (PARTITION BY image_id, created_at, user_id, ip, fingerprint, occurrence),
           value, added
    FROM ranked
    """)

    execute("""
    DELETE FROM source_changes c
    WHERE NOT EXISTS (SELECT 1 FROM source_change_sources s WHERE s.source_change_id = c.id)
    """)

    alter table(:source_changes) do
      remove :value
      remove :added
      remove :updated_at
    end
  end

  def down do
    alter table(:source_changes) do
      add :value, :string
      add :added, :boolean
      add :updated_at, :utc_datetime
    end

    # Reuse the parent for one URL and expand the rest into individual rows.
    execute("""
    UPDATE source_changes c
    SET value = s.source_url, added = s.added, updated_at = c.created_at
    FROM source_change_sources s
    WHERE s.source_change_id = c.id
    """)

    execute("""
    INSERT INTO source_changes (image_id, user_id, ip, fingerprint, created_at, updated_at, value, added)
    SELECT c.image_id, c.user_id, c.ip, c.fingerprint, c.created_at, c.created_at, s.source_url, s.added
    FROM source_changes c
    JOIN source_change_sources s ON s.source_change_id = c.id
    WHERE s.source_url <> c.value
    """)

    alter table(:source_changes) do
      modify :value, :string, null: false
      modify :added, :boolean, null: false
      modify :updated_at, :utc_datetime, null: false
    end

    drop table(:source_change_sources)
  end
end
