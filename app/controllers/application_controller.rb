class ApplicationController < ActionController::Base
  protect_from_forgery with: :exception

  # Размер страницы для списков (хосты, организации, файлы).
  PER_PAGE = 50

  before_action :authenticate_user!
  helper_method :current_user

  helper do
    def page_title
      content_for(:page_title) || "WebAnsible"
    end
  end

  private

  # Простая пагинация без гемов: задаёт @current_page/@total_pages для вьюхи
  # и возвращает scope, обрезанный до страницы. Фильтры (q/type/…) должны быть
  # применены к scope ДО вызова; query-параметры сохраняются в ссылках
  # пагинации автоматически (см. shared/_pagination).
  def paginate(scope)
    total_pages = (scope.count / PER_PAGE.to_f).ceil
    page = params[:page].to_i.clamp(1, [total_pages, 1].max)
    @current_page = page
    @total_pages = total_pages
    scope.offset((page - 1) * PER_PAGE).limit(PER_PAGE)
  end

  def current_user
    return @current_user if defined?(@current_user)
    @current_user = User.find_by(id: session[:user_id]) if session[:user_id]
  end

  def authenticate_user!
    return if current_user
    session[:return_to] = request.fullpath if request.get?
    redirect_to new_session_path, alert: "Необходимо войти в систему"
  end

  def require_admin!
    redirect_to root_path, alert: "У вас нет прав" unless current_user&.admin?
  end

  def require_editor!
    redirect_to root_path, alert: "У вас нет прав" unless current_user&.editor?
  end
end
