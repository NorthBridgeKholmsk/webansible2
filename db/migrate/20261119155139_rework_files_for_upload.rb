# Перестройка вкладки «Файлы» под менеджер дистрибутивных файлов:
# - project_group_id — группы (папки) списка файлов, как у плеев;
# - original_filename / size — метаданные загруженного бинарного файла;
#   содержимое хранится на диске в Rails.root/storage/files/, колонка path
#   несёт относительный от storage путь к файлу;
# - organization_id удалена: файлы не привязаны к организациям.
class ReworkFilesForUpload < ActiveRecord::Migration[7.0]
  def change
    add_reference :files, :project_group, foreign_key: true, index: true

    add_column :files, :original_filename, :string
    add_column :files, :size, :bigint

    remove_foreign_key :files, :organizations
    remove_index :files, :organization_id
    remove_column :files, :organization_id
  end
end