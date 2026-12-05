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

ActiveRecord::Schema[7.0].define(version: 2026_12_02_000001) do
  create_table "api_tokens", force: :cascade do |t|
    t.integer "user_id", null: false
    t.string "token_digest", null: false
    t.datetime "expires_at", null: false
    t.datetime "last_used_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["token_digest"], name: "index_api_tokens_on_token_digest", unique: true
    t.index ["user_id"], name: "index_api_tokens_on_user_id"
  end

  create_table "common_variables", force: :cascade do |t|
    t.string "name", null: false
    t.text "value"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.boolean "encrypted", default: false, null: false
    t.index ["name"], name: "index_common_variables_on_name", unique: true
  end

  create_table "files", force: :cascade do |t|
    t.string "name", null: false
    t.string "path"
    t.text "content"
    t.string "mime_type", default: "application/octet-stream"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "project_group_id"
    t.string "original_filename"
    t.integer "size"
    t.index ["project_group_id"], name: "index_files_on_project_group_id"
  end

  create_table "hosts", force: :cascade do |t|
    t.string "name", null: false
    t.string "ip", null: false
    t.string "login"
    t.string "password"
    t.string "type", default: "Host", null: false
    t.string "os_type", default: "ubuntu", null: false
    t.string "role", default: "web", null: false
    t.integer "organization_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "source", default: "manual", null: false
    t.index ["ip"], name: "index_hosts_on_ip", unique: true
    t.index ["organization_id"], name: "index_hosts_on_organization_id"
  end

  create_table "organizations", force: :cascade do |t|
    t.string "name", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "source", default: "manual", null: false
  end

  create_table "playbook_section_plays", force: :cascade do |t|
    t.integer "playbook_section_id", null: false
    t.integer "play_id", null: false
    t.integer "position", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["play_id"], name: "index_playbook_section_plays_on_play_id"
    t.index ["playbook_section_id"], name: "index_playbook_section_plays_on_playbook_section_id"
  end

  create_table "playbook_sections", force: :cascade do |t|
    t.integer "playbook_id", null: false
    t.string "os_type", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["playbook_id"], name: "index_playbook_sections_on_playbook_id"
  end

  create_table "playbooks", force: :cascade do |t|
    t.string "name", null: false
    t.text "description"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "project_group_id"
    t.index ["project_group_id"], name: "index_playbooks_on_project_group_id"
  end

  create_table "plays", force: :cascade do |t|
    t.string "name", null: false
    t.string "os_type", default: "ubuntu", null: false
    t.text "content"
    t.text "description"
    t.boolean "enabled", default: true, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "project_group_id"
    t.index ["project_group_id"], name: "index_plays_on_project_group_id"
  end

  create_table "project_groups", force: :cascade do |t|
    t.string "name", null: false
    t.string "kind", default: "play", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "parent_id"
    t.index ["kind", "name"], name: "index_project_groups_on_kind_and_name", unique: true
    t.index ["parent_id"], name: "index_project_groups_on_parent_id"
  end

  create_table "runs", force: :cascade do |t|
    t.integer "play_id"
    t.integer "user_id"
    t.string "status", default: "pending", null: false
    t.integer "exit_code"
    t.datetime "started_at"
    t.datetime "finished_at"
    t.text "hosts_snapshot"
    t.text "variables"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "playbook_id"
    t.text "excluded_plays"
    t.index ["play_id"], name: "index_runs_on_play_id"
    t.index ["playbook_id"], name: "index_runs_on_playbook_id"
  end

  create_table "settings", force: :cascade do |t|
    t.string "key", null: false
    t.text "value"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.index ["key"], name: "index_settings_on_key", unique: true
  end

  create_table "users", force: :cascade do |t|
    t.string "login", null: false
    t.string "password_digest", null: false
    t.string "role", default: "admin", null: false
    t.boolean "active", default: true, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.boolean "api_enabled", default: false, null: false
    t.string "api_key_digest"
    t.datetime "api_key_generated_at"
    t.index ["login"], name: "index_users_on_login", unique: true
  end

  create_table "variables", force: :cascade do |t|
    t.string "name", null: false
    t.text "value"
    t.string "variableable_type", null: false
    t.integer "variableable_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.boolean "encrypted", default: false, null: false
    t.index ["variableable_id", "variableable_type", "name"], name: "idx_variables_scope", unique: true
    t.index ["variableable_type", "variableable_id"], name: "index_variables_on_variableable"
  end

  create_table "zabbix_options", force: :cascade do |t|
    t.string "category", null: false
    t.string "label", null: false
    t.string "value", null: false
    t.boolean "enabled", default: true, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["category"], name: "index_zabbix_options_on_category"
  end

  add_foreign_key "api_tokens", "users"
  add_foreign_key "files", "project_groups"
  add_foreign_key "hosts", "organizations"
  add_foreign_key "playbook_section_plays", "playbook_sections"
  add_foreign_key "playbook_section_plays", "plays"
  add_foreign_key "playbook_sections", "playbooks"
  add_foreign_key "playbooks", "project_groups"
  add_foreign_key "plays", "project_groups"
  add_foreign_key "project_groups", "project_groups", column: "parent_id"
  add_foreign_key "runs", "playbooks"
end
