# Короткоживущий API-токен (12 часов), выдаётся при POST /api/login.
# В БД хранится только SHA-256 digest; plaintext показывается один раз при выдаче.
class ApiToken < ApplicationRecord
  TTL = 12.hours

  belongs_to :user

  # SHA-256 от секрета (токена или долгоживущего API-ключа).
  def self.digest_of(value)
    Digest::SHA256.hexdigest(value.to_s)
  end

  # Выдать токен пользователю. Возвращает [plaintext, запись] — plaintext
  # показывается вызывающему один раз и нигде не сохраняется.
  def self.issue!(user)
    plaintext = "wt_" + SecureRandom.hex(24)
    token = create!(
      user: user,
      token_digest: digest_of(plaintext),
      expires_at: TTL.from_now
    )
    [plaintext, token]
  end

  # Найти действующий (не просроченный) токен по plaintext.
  def self.find_valid_by_plaintext(plaintext)
    return nil if plaintext.blank?

    where(token_digest: digest_of(plaintext)).where(expires_at: Time.current..).first
  end
end
