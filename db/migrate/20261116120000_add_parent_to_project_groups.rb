# Иерархия групп (папок): подгруппы внутри групп. NULL — корневая группа,
# глубина вложенности не ограничена. При удалении группы её подгруппы
# поднимаются на уровень выше (dependent: :nullify в модели).
class AddParentToProjectGroups < ActiveRecord::Migration[7.0]
  def change
    add_reference :project_groups, :parent, foreign_key: { to_table: :project_groups }, index: true
  end
end
