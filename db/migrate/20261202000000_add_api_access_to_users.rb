# Доступ к API для пользователей: переключатель + долгоживущий ключ
# (в БД хранится только SHA-256 digest, plaintext показывается один раз).
class AddApiAccessToUsers < ActiveRecord::Migration[7.0]
  def change
    add_column :users, :api_enabled, :boolean, default: false, null: false
    add_column :users, :api_key_digest, :string
    add_column :users, :api_key_generated_at, :datetime
  end
end
