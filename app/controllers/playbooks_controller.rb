# Плейбуки — конструктор из плеев с ветвлением по типу ОС.
class PlaybooksController < ApplicationController
  before_action :set_playbook, only: [:show, :edit, :update, :destroy]

  def index
    load_tree_data
    content_for(:page_title) { "Плейбуки" }
  end

  # Drag&drop: перенос плейбука в группу/подгруппу (project_group_id) или обратно
  # без группы (пустое значение). Ответ — turbo-stream, заменяющий дерево целиком.
  def move_group
    @playbook = Playbook.find(params[:id])
    target_id = params[:project_group_id].presence
    if target_id.present? && ProjectGroup.playbook.find_by(id: target_id).blank?
      return render json: { error: "Группа не найдена" }, status: :unprocessable_entity
    end
    @playbook.update!(project_group_id: target_id)
    load_tree_data
    # turbo-rails 2.x: replace возвращает строку — рендерим через html:.
    # Целем идёт обёртка (дерево + подсказка), чтобы замена не дублировала подсказку.
    render html: turbo_stream.replace("playbooks-tree-wrap", partial: "playbooks/tree")
  end

  def show
    content_for(:page_title) { @playbook.name }
  end

  def new
    @playbook = Playbook.new
    content_for(:page_title) { "Новый плейбук" }
  end

  def create
    @playbook = Playbook.new(playbook_params)
    if @playbook.save
      redirect_to playbook_path(@playbook), notice: "Плейбук сохранён"
    else
      render :new, status: :unprocessable_entity
    end
  end

  def edit
    content_for(:page_title) { "Редактирование: #{@playbook.name}" }
  end

  def update
    if @playbook.update(playbook_params)
      redirect_to playbook_path(@playbook), notice: "Плейбук обновлён"
    else
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    @playbook.destroy
    redirect_to playbooks_path, notice: "Плейбук удалён"
  end

  private

  # Данные для единого дерева списка: все группы (id → группа), корневые по алфавиту,
  # записи по id группы + нераспределённые (верхний уровень) и общее число записей
  # в каждой группе с учётом подгрупп.
  def load_tree_data
    playbooks = Playbook.order(:name)
    @playbook_groups_by_id = ProjectGroup.playbook.to_a.index_by(&:id)
    @root_playbook_groups = ProjectGroup.playbook.roots.order(:name).to_a
    grouped = playbooks.group_by(&:project_group_id)
    @playbooks_by_group = grouped
    @ungrouped_playbooks = grouped.delete(nil) || []
    @playbook_group_totals = ProjectGroup.total_counts(@playbook_groups_by_id, @playbooks_by_group)
  end

  def set_playbook
    @playbook = Playbook.find(params[:id])
  end

  # Вложенные атрибуты в два уровня: ветвления по ОС и плеи внутри них.
  # position у плеев задаёт JS по текущему порядку строк на странице;
  # _destroy — маркеры удаления (JS оставляет только их в форме).
  def playbook_params
    params.require(:playbook).permit(
      :name, :description, :project_group_id,
      sections_attributes: [:id, :os_type, :_destroy,
        section_plays_attributes: [:id, :play_id, :position, :_destroy]]
    )
  end
end