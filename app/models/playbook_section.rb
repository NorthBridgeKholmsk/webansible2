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
end