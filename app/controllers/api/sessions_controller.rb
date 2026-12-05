module Api
  # Логин в API: POST /api/login {login, password} → короткоживущий токен (12 часов).
  class SessionsController < BaseController
    skip_before_action :authenticate_api!

    def create
      user = User.find_by(login: params[:login].to_s)
      if user.nil? || !user.authenticate(params[:password].to_s)
        return render json: { error: "Неверный логин или пароль" }, status: :unauthorized
      end
      unless user.active?
        return render json: { error: "Пользователь неактивен" }, status: :forbidden
      end
      unless user.api_enabled?
        return render json: { error: "Доступ к API не включён для пользователя" }, status: :forbidden
      end

      plaintext, token = ApiToken.issue!(user)
      render json: { token: plaintext, expires_at: token.expires_at }
    end
  end
end
