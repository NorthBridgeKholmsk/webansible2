# Файл проекта — бинарный ассет, который распространяют плейбуки
# (установщики, пакеты, скрипты).
#
# Таблица намеренно называется files, а модель — FileEntry,
# чтобы не конфликтовать с Ruby::File. Содержимое хранится на диске в
# Rails.root/storage/files/; колонка path несёт относительный от storage
# путь («files/<id>-<имя>»). Legacy-записи без файла на диске могут держать
# текст в колонке content — страница show показывает его как раньше.
class FileEntry < ApplicationRecord
  self.table_name = "files"

  belongs_to :project_group, optional: true

  validates :name, presence: true

  # Корень хранилища загруженных файлов (не tmp/ — он чистится Rails'ом).
  def self.storage_root
    Rails.root.join("storage", "files")
  end

  # Безопасное имя файла с диска: только последняя часть пути (защита от
  # path traversal), пустое значение заменяем нейтральным.
  def self.safe_filename(filename)
    base = File.basename(filename.to_s).strip
    base.empty? ? "file" : base
  end

  # Абсолютный путь к файлу на диске; nil, если файла нет (legacy-запись с
  # контентом в БД или ещё не сохранённая запись).
  def disk_path
    return nil if path.blank?

    target = Rails.root.join("storage", path)
    File.exist?(target) ? target : nil
  end

  # Имя для скачивания: оригинальное имя с компьютера, запасной вариант —
  # отображаемое имя (последняя часть пути).
  def download_name
    original_filename.presence || name.to_s.split("/").last || "file"
  end

  # Сохраняет загруженный бинарник на диске и заполняет метаданные.
  # Вызывается после создания записи (нужен id для имени файла); контроллер
  # повторно сохраняет запись, чтобы зафиксировать path/size/mime в БД.
  def store_upload!(upload)
    self.original_filename = upload.original_filename.to_s
    self.size = upload.size
    self.mime_type = upload.content_type.presence || "application/octet-stream"
    FileUtils.mkdir_p(self.class.storage_root)
    self.path = File.join("files", "#{id}-#{self.class.safe_filename(original_filename)}")
    target = Rails.root.join("storage", path)
    File.binwrite(target, upload.read)
    File.chmod(0o644, target)
  end

  # Замена файла при повторной загрузке: старый файл с диска удаляется.
  def replace_upload!(upload)
    old = Rails.root.join("storage", path.to_s) if path.present?
    store_upload!(upload)
    File.delete(old) if old && File.exist?(old) && old != Rails.root.join("storage", path)
  end

  # Удаление файла с диска при удалении записи.
  before_destroy do
    next if path.blank?

    target = Rails.root.join("storage", path)
    File.delete(target) if File.exist?(target)
  end
end
