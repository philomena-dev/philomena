defmodule Philomena.Repo.Migrations.RepairCommissionSheetImages do
  use Ecto.Migration

  def up do
    execute("""
    UPDATE commissions AS commission
    SET sheet_image_id = target.id
    FROM images AS source
    LEFT JOIN images AS target
      ON target.id = source.duplicate_id AND NOT target.hidden_from_users
    WHERE commission.sheet_image_id = source.id AND source.hidden_from_users
    """)
  end

  def down do
    :ok
  end
end
