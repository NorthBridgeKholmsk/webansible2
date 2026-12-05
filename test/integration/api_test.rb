require "test_helper"

# Доступ к API пользователя: логин → короткоживущий токен, списки плеев/плейбуков,
# долгоживущий ключ и отзыв доступов при отключении.
class ApiTest < ActionDispatch::IntegrationTest
  setup do
    @user = User.create!(login: "api-user-#{SecureRandom.hex(3)}", password: "secret123", role: "editor")

    @group = ProjectGroup.create!(name: "API группа-#{SecureRandom.hex(3)}", kind: "play")
    @play = Play.create!(name: "API плей", os_type: "ubuntu", content: "---\n", project_group: @group)

    @pb_group = ProjectGroup.create!(name: "API pb-группа-#{SecureRandom.hex(3)}", kind: "playbook")
    @playbook = Playbook.create!(name: "API плейбук", project_group: @pb_group)
    @playbook.sections.create!(os_type: "ubuntu")
  end

  def api_login(login:, password:)
    post "/api/login", params: { login: login, password: password }, as: :json
  end

  def bearer(token)
    { "Authorization" => "Bearer #{token}" }
  end

  test "логин с неверным паролем возвращает 401" do
    @user.update!(api_enabled: true)
    api_login(login: @user.login, password: "wrong")
    assert_response :unauthorized
    assert_includes response.parsed_body["error"], "Неверный логин или пароль"
  end

  test "логин пользователя с выключенным API возвращает 403" do
    api_login(login: @user.login, password: "secret123")
    assert_response :forbidden
    assert_includes response.parsed_body["error"], "Доступ к API не включён"
  end

  test "полный флоу: логин → токен → списки плеев и плейбуков" do
    @user.update!(api_enabled: true)
    api_login(login: @user.login, password: "secret123")
    assert_response :success
    token = response.parsed_body["token"]
    assert_match %r{\Awt_[0-9a-f]{48}\z}, token

    get "/api/plays", headers: bearer(token)
    assert_response :success
    play_item = response.parsed_body["plays"].find { |p| p["id"] == @play.id }
    refute_nil play_item, "список плеев должен содержать созданный плей"
    assert_equal @play.name, play_item["name"]
    assert_equal "ubuntu", play_item["os_type"]
    assert_equal @group.name, play_item["group"]

    get "/api/playbooks", headers: bearer(token)
    assert_response :success
    pb_item = response.parsed_body["playbooks"].find { |p| p["id"] == @playbook.id }
    refute_nil pb_item, "список плейбуков должен содержать созданный плейбук"
    assert_equal ["ubuntu"], pb_item["os_types"]
    assert_equal @pb_group.name, pb_item["group"]

    # Использование токена фиксируется.
    assert ApiToken.find_by(user: @user).last_used_at.present?
  end

  test "запрос без заголовка или с неверным токеном возвращает 401" do
    get "/api/plays"
    assert_response :unauthorized

    get "/api/plays", headers: bearer("wt_invalid")
    assert_response :unauthorized
  end

  test "ключ, сгенерированный через POST user_api_key_path, работает как Bearer" do
    # Вход в UI (сессия) — ключ генерируется из формы редактирования пользователя.
    post sessions_path, params: { login: @user.login, password: "secret123" }
    assert_response :redirect

    @user.update!(api_enabled: true)
    post user_api_key_path(@user)
    assert_response :success
    key = response.parsed_body["api_key"]
    assert_match %r{\Awa_[0-9a-f]{48}\z}, key

    get "/api/plays", headers: bearer(key)
    assert_response :success
  end

  test "генерация ключа без включённого API возвращает ошибку, а не редирект" do
    post sessions_path, params: { login: @user.login, password: "secret123" }
    assert_response :redirect

    # JSON-запрос (как из формы редактирования) — 409 с текстом ошибки.
    post user_api_key_path(@user), as: :json
    assert_response :conflict
    assert_match /Сначала включите доступ к API/, response.parsed_body["error"]

    # HTML-запрос — редирект на страницу редактирования с алертом.
    post user_api_key_path(@user)
    assert_redirected_to edit_user_path(@user)
  end

  test "перегенерация ключа инвалидирует старый" do
    post sessions_path, params: { login: @user.login, password: "secret123" }
    @user.update!(api_enabled: true)

    post user_api_key_path(@user)
    old_key = response.parsed_body["api_key"]
    post user_api_key_path(@user)
    new_key = response.parsed_body["api_key"]
    refute_equal old_key, new_key

    get "/api/plays", headers: bearer(old_key)
    assert_response :unauthorized, "старый ключ должен перестать работать"

    get "/api/plays", headers: bearer(new_key)
    assert_response :success, "новый ключ должен работать"
  end

  test "отключение API отзывает доступы" do
    @user.update!(api_enabled: true)
    api_login(login: @user.login, password: "secret123")
    token = response.parsed_body["token"]

    post sessions_path, params: { login: @user.login, password: "secret123" }
    post user_api_key_path(@user)
    key = response.parsed_body["api_key"]

    @user.update!(api_enabled: false)
    assert_nil @user.api_key_digest, "digest ключа должен очищаться при отключении"

    get "/api/plays", headers: bearer(token)
    assert_response :forbidden, "токен распознан, но доступ выключен — 403"

    get "/api/plays", headers: bearer(key)
    assert_response :unauthorized, "ключ больше не совпадает ни с одним digest — 401"
  end

  test "в форме пользователя есть переключатель API и блок ключа" do
    post sessions_path, params: { login: @user.login, password: "secret123" }

    patch user_path(@user), params: { user: { api_enabled: 1 } }
    assert_response :redirect
    assert @user.reload.api_enabled?

    get edit_user_path(@user)
    assert_response :success
    assert_includes response.body, "Доступ к API"
    assert_includes response.body, "Сгенерировать API-ключ"
  end
end