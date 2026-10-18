# Ветвление плейбука по типу ОС (секция конструктора).
class PlaybookSection < ApplicationRecord
  belongs_to :playbook
  has_many :section_plays, -> { order(:position, :id) }, class_name: "PlaybookSectionPlay", dependent: :destroy
  has_many :plays, through: :section_plays

  # Пустые новые строки конструктора (плей в выпадающем списке ещё не выбран)
  # отбрасываем: без play_id запись невалидна и роняла бы весь сабмит формы.
  accepts_nested_attributes_for :section_plays, allow_destroy: true,
    reject_if: ->(attrs) { attrs["id"].blank? && attrs["play_id"].to_s.blank? }

  validates :os_type, presence: true

  # Одно ветвление на ОС в плейбуке. Проверка по in-memory коллекции (не по БД),
  # чтобы «удалил ветвление A и занял его ОС у B» в одном сохранении не падало ложно.
  validate :os_type_unique_within_playbook, unless: -> { marked_for_destruction? }

  def os_type_unique_within_playbook
    return if playbook.nil? || os_type.blank?
    taken = playbook.sections.any? do |s|
      s != self && !s.marked_for_destruction? && s.os_type == os_type
    end
    errors.add(:os_type, "уже есть ветвление с такой ОС") if taken
  end
end