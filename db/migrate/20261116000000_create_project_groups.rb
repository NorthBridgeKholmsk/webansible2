# Группы (папки) проекта для организации списков плеев и плейбуков.
# kind — к какому списку относится группа ("play"/"playbook"): имена уникальны
# внутри одного списка, но одинаковые названия в плеях и плейбуках допустимы.
class CreateProjectGroups < ActiveRecord::Migration[7.0]
  def change
    create_table :project_groups do |t|
      t.string :name, null: false
      t.string :kind, null: false, default: "play"
      t.timestamps
    end
    add_index :project_groups, [:kind, :name], unique: true

    # Привязка записей к группам; NULL = «без группы».
    add_reference :plays, :project_group, foreign_key: { to_table: :project_groups }
    add_reference :playbooks, :project_group, foreign_key: { to_table: :project_groups }
  end
end
