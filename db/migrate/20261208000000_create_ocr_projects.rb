class CreateOcrProjects < ActiveRecord::Migration[8.1]
  def change
    create_table :projects do |table|
      table.string :fingerprint, null: false, index: { unique: true }
      table.string :name, null: false
      table.integer :total, null: false
      table.integer :last_page, default: 1, null: false
      table.string :mode, default: "idle", null: false
      table.json :detection_queue, default: [], null: false
      table.integer :detection_generation, default: 0, null: false
      table.datetime :detection_priority_at
      table.timestamps
    end

    create_table :pages do |table|
      table.references :project, null: false, foreign_key: true, index: false
      table.integer :number, null: false
      table.integer :revision, default: 0, null: false
      table.boolean :detected, default: false, null: false
      table.boolean :approved, default: false, null: false
      table.string :error
      table.json :zones, default: [], null: false
      table.json :deleted_boxes, default: [], null: false
      table.boolean :manual_order, default: false, null: false
      table.timestamps
      table.index %i[project_id number], unique: true
    end

    create_table :page_examples do |table|
      table.references :project, null: false, foreign_key: true, index: false
      table.integer :number, null: false
      table.json :zones, default: [], null: false
      table.timestamps
      table.index %i[project_id number], unique: true
    end
  end
end
