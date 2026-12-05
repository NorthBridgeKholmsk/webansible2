# Пользователь приложения (вход в UI).
#
# Аутентификация — has_secure_password (bcrypt-хэш в password_digest);
# сессия хранит только user_id (см. ApplicationController#current_user).
class User < ApplicationRecord
  has_secure_password

  validates :login, presence: true, uniqueness: { case_sensitive: false }
  validates :password, length: { minimum: 2 }, allow_nil: true

  # Роль пользователя:
  #   admin  — полный доступ (пользователи, настройки, синхронизация Zabbix);
  #   editor — работа с данными (организации, хосты, плеи, запуски).
  enum role: { admin: "admin", editor: "editor" }

  # Короткоживущие API-токены (от POST /api/login); удаляются вместе с пользователем.
  has_many :api_tokens, dependent: :destroy

  def full_name
    login
  end

  # Долгоживущий API-ключ: показывается один раз при генерации, в БД — digest.
  def generate_api_key!
    raise "API access is not enabled for this user" unless api_enabled?

    plaintext = "wa_" + SecureRandom.hex(24)
    update!(api_key_digest: ApiToken.digest_of(plaintext), api_key_generated_at: Time.current)
    plaintext
  end

  # Сравнение ключа с сохранённым digest в постоянном времени.
  # Если доступ к API выключен — ключ недействителен независимо от того,
  # успел ли очиститься digest (страховка от устаревших записей).
  def authenticate_api_key?(key)
    return false unless api_enabled?
    return false if api_key_digest.blank? || key.blank?

    ActiveSupport::SecurityUtils.secure_compare(api_key_digest, ApiToken.digest_of(key))
  end

  private

  # Отключение доступа к API отзывает долгоживущий ключ. Короткоживущие токены
  # остаются в БД до истечения TTL, но отклоняются с 403 (см. Api::BaseController).
  def revoke_api_key_on_disable!
    return unless api_enabled_changed? && !api_enabled

    self.api_key_digest = nil
    self.api_key_generated_at = nil
  end

  before_save :revoke_api_key_on_disable!
end
