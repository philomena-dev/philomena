defmodule Philomena.Repo.Migrations.RepairCommissionItemExampleImages do
  use Ecto.Migration

  def up do
    execute("""
    UPDATE commission_items AS item
    SET example_image_id = target.id
    FROM images AS source
    LEFT JOIN images AS target
      ON target.id = source.duplicate_id AND NOT target.hidden_from_users
    WHERE item.example_image_id = source.id AND source.hidden_from_users
    """)
  end

  def down do
    :ok
  end
end
