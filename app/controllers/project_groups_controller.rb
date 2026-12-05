# Группы (папки) проекта для списков плеев/плейбуков. Создаются, переименовываются
# и удаляются инлайн-формами на страницах списков; kind приходит из формы (hidden).
class ProjectGroupsController < ApplicationController
  def create
    p = group_create_params
    # Родитель (для подгрупп) должен существовать и быть из того же списка —
    # иначе создаём корневую группу, чтобы не терять введённое имя.
    if p[:parent_id].present? && ProjectGroup.find_by(id: p[:parent_id], kind: p[:kind]).blank?
      p[:parent_id] = nil
    end
    @group = ProjectGroup.new(p)
    if @group.save
      redirect_to group_index_path(@group), notice: "Группа «#{@group.name}» создана"
    else
      redirect_to group_index_path(@group), alert: "Не удалось создать группу: #{group_errors(@group)}"
    end
  end

  def update
    @group = ProjectGroup.find(params[:id])
    if @group.update(name: params.dig(:project_group, :name))
      redirect_to group_index_path(@group), notice: "Группа переименована"
    else
      redirect_to group_index_path(@group), alert: "Не удалось переименовать группу: #{group_errors(@group)}"
    end
  end

  def destroy
    @group = ProjectGroup.find(params[:id])
    # Записи группы не удаляются — dependent: :nullify переводит их в «Без группы».
    @group.destroy
    redirect_to group_index_path(@group), notice: "Группа удалена"
  end

  private

  def group_create_params
    p = params.require(:project_group).permit(:name, :kind, :parent_id)
    # kind только из допустимых значений — иначе группа не привяжется ни к одному списку.
    p[:kind] = nil unless ProjectGroup.kinds.include?(p[:kind].to_s)
    p
  end

  def group_index_path(group)
    case group.kind
    when "play" then plays_path
    when "playbook" then playbooks_path
    else files_path # kind "file": группы создаются на странице списка файлов
    end
  end

  def group_errors(group)
    group.errors.full_messages.to_sentence
  end
end
