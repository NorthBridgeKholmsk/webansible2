# Группа (папка) проекта для организации списка плеев, плейбуков или файлов.
# kind определяет, к какому списку относится группа: имена уникальны внутри
# одного списка, но «deploy» может быть и в плеях, и в плейбуках одновременно.
# Группы образуют дерево (parent_id): подгруппы живут внутри родительской
# секции на страницах списков; глубина не ограничена.
class ProjectGroup < ApplicationRecord
  enum kind: { play: "play", playbook: "playbook", file: "file" }

  # Удаление группы записи не удаляет — они попадают в секцию «Без группы».
  has_many :plays, dependent: :nullify
  has_many :playbooks, dependent: :nullify
  has_many :files, class_name: "FileEntry", dependent: :nullify

  # Иерархия: при удалении группы её подгруппы поднимаются на уровень выше.
  belongs_to :parent, class_name: "ProjectGroup", optional: true
  has_many :children, class_name: "ProjectGroup", foreign_key: :parent_id, dependent: :nullify

  validates :name, presence: true
  validates :name, uniqueness: { scope: :kind, case_sensitive: false }
  validate :same_kind_as_parent
  validate :not_own_descendant

  # Корневые группы (верхний уровень списка).
  scope :roots, -> { where(parent_id: nil) }

  # Плоский список [лейбл, id] для селектов форм: лейбл — путь по дереву
  # вида «Родитель / Подгруппа», порядок — по полному пути (дерево сверху вниз).
  def self.select_options(kind)
    groups = where(kind: kind).to_a
    by_id = groups.index_by(&:id)
    label_for = lambda do |g|
      p = g.parent_id && by_id[g.parent_id]
      p ? "#{label_for.call(p)} / #{g.name}" : g.name
    end
    groups.sort_by { |g| label_for.call(g) }.map { |g| [label_for.call(g), g.id] }
  end

  # Общее число записей в группах с учётом всех вложенных подгрупп: id → количество.
  # groups_by_id — все группы списка (id → группа), items_by_group — записи по id группы.
  def self.total_counts(groups_by_id, items_by_group)
    memo = {}
    count = lambda do |id|
      return 0 if id.nil? || !groups_by_id.key?(id)

      memo.fetch(id) do
        direct = (items_by_group[id] || []).size
        nested = groups_by_id.values.select { |g| g.parent_id == id }.sum { |c| count.call(c.id) }
        memo[id] = direct + nested
      end
    end
    groups_by_id.keys.each { |id| count.call(id) }
    memo
  end

  private

  # Подгруппа может жить только внутри группы того же списка (kind).
  def same_kind_as_parent
    return if parent.nil? || parent.kind == kind

    errors.add(:parent_id, "должна совпадать со списком группы")
  end

  # Защита от циклов: нельзя сделать родителем себя или своего потомка.
  def not_own_descendant
    return if parent_id.blank? || new_record?

    node = parent
    while node && node.id != id
      node = node.parent
    end
    errors.add(:parent_id, "нельзя переместить группу внутрь себя") if node&.id == id
  end
end
