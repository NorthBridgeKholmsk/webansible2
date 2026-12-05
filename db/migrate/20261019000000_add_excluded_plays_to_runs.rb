# Запуск плейбука может исключать часть плеев из конкретного запуска.
# Храним снапшот исключённых (ОС ветвления + имя плея), чтобы страница запуска
# показывала, что было пропущено, даже если сам плейбук потом изменят/удалют.
class AddExcludedPlaysToRuns < ActiveRecord::Migration[7.0]
  def change
    add_column :runs, :excluded_plays, :text
  end
end
