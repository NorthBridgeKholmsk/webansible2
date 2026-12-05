class PlaysController < ApplicationController
  before_action :set_play, only: [:show, :edit, :update, :destroy]

  def index
    load_tree_data
    content_for(:page_title) { "Плеи" }
  end

  # Drag&drop: перенос плея в группу/подгруппу (project_group_id) или обратно
  # без группы (пустое значение). Ответ — turbo-stream, заменяющий дерево целиком.
  def move_group
    @play = Play.find(params[:id])
    target_id = params[:project_group_id].presence
    if target_id.present? && ProjectGroup.play.find_by(id: target_id).blank?
      return render json: { error: "Группа не найдена" }, status: :unprocessable_entity
    end
    @play.update!(project_group_id: target_id)
    load_tree_data
    # turbo-rails 2.x: replace возвращает строку — рендерим через html:.
    # Целем идёт обёртка (дерево + подсказка), чтобы замена не дублировала подсказку.
    render html: turbo_stream.replace("plays-tree-wrap", partial: "plays/tree")
  end

  def show
    content_for(:page_title) { @play.name }
  end

  def new
    @play = Play.new
    # Для нового плея в поле «Содержимое» сразу подставляем шаблон.
    @play.content = default_play_content unless @play.persisted?
    content_for(:page_title) { "Новый плей" }
  end

  def create
    @play = Play.new(play_params)
    if @play.save
      redirect_to play_path(@play), notice: "Плей сохранён"
    else
      render :new, status: :unprocessable_entity
    end
  end

  def edit
    content_for(:page_title) { "Редактирование: #{@play.name}" }
  end

  def update
    if @play.update(play_params)
      redirect_to play_path(@play), notice: "Плей обновлён"
    else
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    @play.destroy
    redirect_to plays_path, notice: "Плей удалён"
  end

  private

  # Данные для единого дерева списка: все группы (id → группа), корневые по алфавиту,
  # записи по id группы + нераспределённые (верхний уровень) и общее число записей
  # в каждой группе с учётом подгрупп.
  def load_tree_data
    plays = Play.order(:name)
    @play_groups_by_id = ProjectGroup.play.to_a.index_by(&:id)
    @root_play_groups = ProjectGroup.play.roots.order(:name).to_a
    grouped = plays.group_by(&:project_group_id)
    @plays_by_group = grouped
    @ungrouped_plays = grouped.delete(nil) || []
    @play_group_totals = ProjectGroup.total_counts(@play_groups_by_id, @plays_by_group)
  end

  def set_play
    @play = Play.find(params[:id])
  end

  # Шаблон содержимого нового плея (YAML). Подставляется в форму создания.
  def default_play_content
    "---\n- host: all\n  tasks:\n"
  end

  def play_params
    params.require(:play).permit(:name, :os_type, :content, :description, :enabled, :project_group_id)
  end
end