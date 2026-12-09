# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2026_12_09_192500) do
  create_table "active_storage_attachments", force: :cascade do |t|
    t.string "name", null: false
    t.string "record_type", null: false
    t.bigint "record_id", null: false
    t.bigint "blob_id", null: false
    t.datetime "created_at", null: false
    t.index ["blob_id"], name: "index_active_storage_attachments_on_blob_id"
    t.index ["record_type", "record_id", "name", "blob_id"], name: "index_active_storage_attachments_uniqueness", unique: true
  end

  create_table "active_storage_blobs", force: :cascade do |t|
    t.string "key", null: false
    t.string "filename", null: false
    t.string "content_type"
    t.text "metadata"
    t.string "service_name", null: false
    t.bigint "byte_size", null: false
    t.string "checksum"
    t.datetime "created_at", null: false
    t.index ["key"], name: "index_active_storage_blobs_on_key", unique: true
  end

  create_table "active_storage_variant_records", force: :cascade do |t|
    t.bigint "blob_id", null: false
    t.string "variation_digest", null: false
    t.index ["blob_id", "variation_digest"], name: "index_active_storage_variant_records_uniqueness", unique: true
  end

  create_table "ocr_tasks", force: :cascade do |t|
    t.integer "project_id"
    t.string "kind", null: false
    t.string "status", default: "queued", null: false
    t.string "phase"
    t.integer "page_number"
    t.string "zone_id"
    t.integer "processed", default: 0, null: false
    t.integer "total", default: 1, null: false
    t.json "settings", null: false
    t.json "result"
    t.text "error"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["project_id", "kind", "page_number", "zone_id"], name: "idx_on_project_id_kind_page_number_zone_id_1ea681cdfb"
    t.index ["project_id"], name: "index_ocr_tasks_on_project_id"
    t.index ["status"], name: "index_ocr_tasks_on_status"
  end

  create_table "page_examples", force: :cascade do |t|
    t.integer "project_id", null: false
    t.integer "number", null: false
    t.json "zones", default: [], null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["project_id", "number"], name: "index_page_examples_on_project_id_and_number", unique: true
  end

  create_table "pages", force: :cascade do |t|
    t.integer "project_id", null: false
    t.integer "number", null: false
    t.integer "revision", default: 0, null: false
    t.boolean "detected", default: false, null: false
    t.boolean "approved", default: false, null: false
    t.string "error"
    t.json "zones", default: [], null: false
    t.json "deleted_boxes", default: [], null: false
    t.boolean "manual_order", default: false, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["project_id", "number"], name: "index_pages_on_project_id_and_number", unique: true
  end

  create_table "projects", force: :cascade do |t|
    t.string "fingerprint", null: false
    t.string "name", null: false
    t.integer "total", null: false
    t.integer "last_page", default: 1, null: false
    t.string "mode", default: "idle", null: false
    t.json "detection_queue", default: [], null: false
    t.integer "detection_generation", default: 0, null: false
    t.datetime "detection_priority_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["fingerprint"], name: "index_projects_on_fingerprint", unique: true
  end

  add_foreign_key "active_storage_attachments", "active_storage_blobs", column: "blob_id"
  add_foreign_key "active_storage_variant_records", "active_storage_blobs", column: "blob_id"
  add_foreign_key "ocr_tasks", "projects"
  add_foreign_key "page_examples", "projects"
  add_foreign_key "pages", "projects"
end
