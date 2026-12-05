module Api
  # Базовый контроллер JSON API (без HTML и CSRF).
  # Аутентификация — заголовок "Authorization: Bearer <секрет>", где секрет —
  # либо короткоживущий токен от POST /api/login, либо долгоживущий ключ пользователя.
  class BaseController < ActionController::API
    before_action :authenticate_api!

    private

    def current_api_user
      return @current_api_user if defined?(@current_api_user)

      @current_api_user = nil
      bearer = bearer_token
      return unless bearer.present?

      token = ApiToken.find_valid_by_plaintext(bearer)
      if token
        # update_column — без валидаций и без изменения updated_at.
        token.update_column(:last_used_at, Time.current)
        @current_api_user = token.user
        return @current_api_user
      end

      user = User.find_by(api_key_digest: ApiToken.digest_of(bearer))
      @current_api_user = user if user&.authenticate_api_key?(bearer)
    end

    def authenticate_api!
      user = current_api_user
      if user.nil?
        render json: { error: "Не передан токен, либо он неверен или просрочен" }, status: :unauthorized
      elsif !user.active?
        render json: { error: "Пользователь неактивен" }, status: :forbidden
      elsif !user.api_enabled?
        render json: { error: "Доступ к API не включён для пользователя" }, status: :forbidden
      end
    end

    # Значение из заголовка Authorization вида "Bearer <токен>".
    def bearer_token
      header = request.headers["Authorization"].to_s
      header.start_with?("Bearer ") ? header[7..] : nil
    end

    # Ищет цель по имени (плей или плейбук) и кладёт её в @play/@playbook.
    # Без type — сначала плей, затем плейбук; если оба существуют с одним именем,
    # требует уточнения через type (409). Возвращает false, если ошибка отрисована.
    def resolve_target(name)
      play = Play.find_by(name: name)
      playbook = Playbook.find_by(name: name)

      case params[:type].to_s
      when "play"
        @play = play
      when "playbook"
        @playbook = playbook
      when ""
        if play && playbook
          render json: { error: "Имя «#{name}» неоднозначно: существуют и плей, и плейбук. Уточните type (\"play\" или \"playbook\")" }, status: :conflict and return false
        end

        @play = play
        @playbook = playbook
      else
        render json: { error: 'type должен быть "play" или "playbook"' }, status: :unprocessable_entity and return false
      end

      label = case params[:type].to_s
              when "play" then "Плей"
              when "playbook" then "Плейбук"
              else "Плей или плейбук"
              end
      render json: { error: "#{label} «#{name}» не найден" }, status: :not_found and return false if @play.nil? && @playbook.nil?

      true
    end
  end
end
