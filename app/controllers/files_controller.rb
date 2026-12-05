# Файлы проекта — бинарные ассеты, которые распространяют плейбуки.
# Список — единое дерево групп (kind "file"), как у плеев; загрузка —
# multipart-формой из диалога на странице списка.
class FilesController < ApplicationController
  before_action :set_file, only: [:show, :edit, :update, :destroy, :download]

  def index
    load_tree_data
    content_for(:page_title) { "Файлы" }
  end

  # Drag&drop: перенос файла в группу/подгруппу (project_group_id) или обратно
  # без группы (пустое значение). Ответ — turbo-stream, заменяющий дерево целиком.
  def move_group
    @file = FileEntry.find(params[:id])
    target_id = params[:project_group_id].presence
    if target_id.present? && ProjectGroup.file.find_by(id: target_id).blank?
      return render json: { error: "Группа не найдена" }, status: :unprocessable_entity
    end
    @file.update!(project_group_id: target_id)
    load_tree_data
    # turbo-rails 2.x: replace возвращает строку — рендерим через html:.
    # Целем идёт обёртка (дерево + подсказка), чтобы замена не дублировала подсказку.
    render html: turbo_stream.replace("files-tree-wrap", partial: "files/tree")
  end

  def show
    content_for(:page_title) { @file.name }
  end

  # Загрузка файла с компьютера (диалог на странице списка): multipart-форма
  # file_entry[upload] + отображаемое имя + группа. Имя по умолчанию — имя файла.
  def create
    upload = uploaded_file
    return redirect_to files_path, alert: "Выберите файл для загрузки" unless upload

    @file = FileEntry.new(name: display_name(upload), project_group_id: permitted_group_id)
    if @file.save
      begin
        @file.store_upload!(upload) # пишет бинарник на диск, заполняет path/size/mime
        @file.save!                 # фиксируем метаданные в БД
      rescue StandardError => e
        Rails.logger.error("File ##{@file.id} upload failed: #{e.message}")
        @file.destroy if @file.persisted?
        return redirect_to files_path, alert: "Не удалось сохранить файл на сервере"
      end
      redirect_to files_path, notice: "Файл «#{@file.name}» загружен"
    else
      redirect_to files_path, alert: "Не удалось сохранить файл: #{@file.errors.full_messages.to_sentence}"
    end
  end

  def edit
    @group_options = ProjectGroup.select_options("file")
    content_for(:page_title) { "Редактирование: #{@file.name}" }
  end

  # Смена имени/группы + опциональная замена файла (повторная загрузка).
  def update
    upload = uploaded_file
    if @file.update(name: params.dig(:file_entry, :name), project_group_id: permitted_group_id)
      if upload
        begin
          @file.replace_upload!(upload)
          @file.save!
        rescue StandardError => e
          Rails.logger.error("File ##{@file.id} re-upload failed: #{e.message}")
          return redirect_to file_path(@file), alert: "Не удалось заменить файл на сервере"
        end
        redirect_to files_path, notice: "Файл «#{@file.name}» обновлён"
      else
        redirect_to file_path(@file), notice: "Файл обновлён"
      end
    else
      @group_options = ProjectGroup.select_options("file")
      render :edit, status: :unprocessable_entity
    end
  end

  # Скачивание файла с сервера (оригинальное имя).
  def download
    target = @file.disk_path
    if target.nil?
      return redirect_to file_path(@file), alert: "Файл отсутствует на сервере"
    end
    send_file target, filename: @file.download_name, disposition: "attachment"
  end

  def destroy
    @file.destroy # before_destroy удаляет бинарник с диска
    redirect_to files_path, notice: "Файл удалён"
  end

  private

  # Данные для единого дерева списка: все группы (id → группа), корневые по алфавиту,
  # записи по id группы + нераспределённые (верхний уровень) и общее число записей
  # в каждой группе с учётом подгрупп.
  def load_tree_data
    files = FileEntry.order(:name)
    @file_groups_by_id = ProjectGroup.file.to_a.index_by(&:id)
    @root_file_groups = ProjectGroup.file.roots.order(:name).to_a
    grouped = files.group_by(&:project_group_id)
    @files_by_group = grouped
    @ungrouped_files = grouped.delete(nil) || []
    @file_group_totals = ProjectGroup.total_counts(@file_groups_by_id, @files_by_group)
  end

  def set_file
    @file = FileEntry.find(params[:id])
  end

  # Multipart-поле загрузки; nil, если файл не выбран (или пустая заглушка).
  def uploaded_file
    upload = params.dig(:file_entry, :upload)
    return nil unless upload.is_a?(ActionDispatch::Http::UploadedFile)

    upload.size.to_i.positive? ? upload : nil
  end

  # Отображаемое имя: из формы; пустое — оригинальное имя файла.
  def display_name(upload)
    params.dig(:file_entry, :name).presence || FileEntry.safe_filename(upload.original_filename)
  end

  # Группа только из списка файлов (kind "file"); чужая/несуществующая — без группы.
  def permitted_group_id
    id = params.dig(:file_entry, :project_group_id).presence
    return nil if id.blank?

    ProjectGroup.file.exists?(id) ? id.to_i : nil
  end
end