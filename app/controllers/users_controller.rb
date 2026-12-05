class UsersController < ApplicationController
  before_action :set_user, only: [:edit, :update, :destroy, :generate_api_key]

  def index
    @users = User.order(:login)
    content_for(:page_title) { "Пользователи" }
  end

  def new
    @user = User.new
    content_for(:page_title) { "Новый пользователь" }
  end

  def create
    @user = User.new(user_params)
    if @user.save
      redirect_to users_path, notice: "Пользователь создан"
    else
      render :new, status: :unprocessable_entity
    end
  end

  def edit
    content_for(:page_title) { "Редактирование: #{@user.login}" }
  end

  def update
    params_user = user_params
    params_user = params_user.except(:password) if params[:user][:password].blank?
    if @user.update(params_user)
      redirect_to users_path, notice: "Пользователь обновлён"
    else
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    # Нельзя удалить собственный аккаунт — иначе админ заблокирует себя.
    if @user == current_user
      redirect_to users_path, alert: "Нельзя удалить собственный аккаунт"
    else
      @user.destroy
      redirect_to users_path, notice: "Пользователь удалён"
    end
  end

  # Генерация долгоживущего API-ключа — показывается пользователю один раз.
  def generate_api_key
    unless @user.api_enabled?
      # JSON-запрос из формы редактирования — понятная ошибка вместо редиректа,
      # за которым fetch ушёл бы в 406 UnknownFormat.
      if request.format.json?
        return render json: { error: "Сначала включите доступ к API и сохраните изменения" }, status: :conflict
      end

      return redirect_to edit_user_path(@user), alert: "Сначала включите доступ к API"
    end

    render json: { api_key: @user.generate_api_key! }
  end

  private

  def set_user
    @user = User.find(params[:id])
  end

  def user_params
    params.require(:user).permit(:login, :password, :password_confirmation, :role, :active, :api_enabled)
  end
end