class CreateOcrTasks < ActiveRecord::Migration[8.1]
  def change
    create_table :ocr_tasks do |table|
      table.references :project, null: false, foreign_key: true
      table.string :kind, null: false
      table.string :status, null: false, default: "queued"
      table.string :phase
      table.integer :page_number
      table.string :zone_id
      table.integer :processed, null: false, default: 0
      table.integer :total, null: false, default: 1
      table.json :settings, null: false
      table.json :result
      table.text :error
      table.timestamps

      table.index [:project_id, :kind, :page_number, :zone_id]
      table.index :status
    end
  end
end
