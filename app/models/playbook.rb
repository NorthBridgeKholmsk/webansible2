# Плейбук — конструктор из плеев: набор ветвлений (секций) по типу ОС,
# внутри каждой секции упорядоченный список плеев, выполняемых по порядку.
class Playbook < ApplicationRecord
  has_many :sections, -> { order(:id) }, class_name: "PlaybookSection", dependent: :destroy

  accepts_nested_attributes_for :sections, allow_destroy: true

  # Группа (папка) для организации списка; NULL — «без группы».
  belongs_to :project_group, optional: true

  validates :name, presence: true

  # ОС всех ветвлений плейбука (для списка плейбуков). Дублей ОС в пределах
  # плейбука быть не может (валидация), distinct — страховка.
  def os_types
    sections.distinct.order(:id).pluck(:os_type)
  end
end