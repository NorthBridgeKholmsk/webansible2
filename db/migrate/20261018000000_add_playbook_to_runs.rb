# Запуск стал полиморфным по объекту: Run относится либо к плею, либо к
# плейбуку (ровно одному — см. валидацию в Run). play_id разблокируем,
# добавляем playbook_id.
class AddPlaybookToRuns < ActiveRecord::Migration[7.0]
  def change
    add_reference :runs, :playbook, foreign_key: true
    change_column_null :runs, :play_id, true
  end
end
