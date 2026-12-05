require "test_helper"

# Переменные плея/плейбука через JSON API: GET /api/variables?name=<имя>.
# Запусков не создаёт, spawn стабить не нужно. Разрешение цели по имени —
# та же семантика, что у POST /api/runs (409 при неоднозначности и т.д.).
class ApiVariablesTest < ActionDispatch::IntegrationTest
  PLAY_YAML = <<~YAML
    ---
    - name: First block
      hosts: all
      vars:
        app_env: staging
        ports: [80, 443]
        nested:
          key: value
        db_password: secret123
      tasks: []

    - name: Second block
      hosts: all
      vars:
        app_env: production # дубликат — побеждает первое вхождение
        extra_var: "true"
      tasks: []
  YAML

  PB_PLAY_A_YAML = <<~YAML
    ---
    - name: Play A
      hosts: all
      vars:
        shared_var: from_a
        only_a: 1
      tasks: []
  YAML

  PB_PLAY_B_YAML = <<~YAML
    ---
    - name: Play B
      hosts: all
      vars:
        shared_var: from_b # дубликат — первое вхождение (play A) побеждает
        only_b: 2
      tasks: []
  YAML

  setup do
    @user = User.create!(login: "apivar-#{SecureRandom.hex(3)}", password: "secret123", role: "editor")
    @user.update!(api_enabled: true)

    @play = Play.create!(name: "apivar-play-#{SecureRandom.hex(3)}", os_type: "ubuntu", content: PLAY_YAML)
    @broken_play = Play.create!(name: "apivar-broken-#{SecureRandom.hex(3)}", os_type: "ubuntu", content: "not: [valid yaml")

    # Плейбук из двух плеев с пересекающимися именами переменных.
    @playbook = Playbook.create!(name: "apivar-pb-#{SecureRandom.hex(3)}")
    section_a = @playbook.sections.create!(os_type: "linux_hosts")
    section_b = @playbook.sections.create!(os_type: "winbox")
    play_a = Play.create!(name: "apivar-pba-#{SecureRandom.hex(3)}", os_type: "ubuntu", content: PB_PLAY_A_YAML)
    play_b = Play.create!(name: "apivar-pbb-#{SecureRandom.hex(3)}", os_type: "winbox", content: PB_PLAY_B_YAML)
    section_a.section_plays.create!(play: play_a, position: 0)
    section_b.section_plays.create!(play: play_b, position: 0)
  end

  def api_token
    post "/api/login", params: { login: @user.login, password: "secret123" }, as: :json
    response.parsed_body["token"]
  end

  def bearer(token)
    { "Authorization" => "Bearer #{token}" }
  end

  test "переменные плея по имени: порядок, структурированные значения, маска секретов" do
    get "/api/variables", params: { name: @play.name }, headers: bearer(api_token)

    assert_response :success
    body = response.parsed_body
    assert_equal @play.name, body["name"]
    assert_equal "play", body["type"]

    vars = body["variables"].to_h { |v| [v["name"], v["value"]] }
    # Порядок появления в файле (первое вхождение при дубликате).
    assert_equal %w[app_env ports nested db_password extra_var], body["variables"].map { |v| v["name"] }
    assert_equal "staging", vars["app_env"]
    assert_equal [80, 443], vars["ports"]
    assert_equal({ "key" => "value" }, vars["nested"])
    assert_equal "true", vars["extra_var"]
    # «Секретное» имя — значение не отдаётся.
    assert_equal "***", vars["db_password"]
  end

  test "переменные плейбука: объединение всех плеев, первое вхождение побеждает" do
    get "/api/variables", params: { name: @playbook.name }, headers: bearer(api_token)

    assert_response :success
    body = response.parsed_body
    assert_equal "playbook", body["type"]

    vars = body["variables"].to_h { |v| [v["name"], v["value"]] }
    # Скалярные значения парсер приводит к строкам (PlayVariableParser#coerce_value).
    assert_equal({ "shared_var" => "from_a", "only_a" => "1", "only_b" => "2" }, vars)
  end

  test "плей и плейбук с одним именем: без type — 409, с type — нужная цель" do
    dup_name = "apivar-dup-#{SecureRandom.hex(3)}"
    Play.create!(name: dup_name, os_type: "ubuntu", content: PLAY_YAML)
    Playbook.create!(name: dup_name)

    get "/api/variables", params: { name: dup_name }, headers: bearer(api_token)
    assert_response :conflict
    assert_includes response.parsed_body["error"], "type"

    get "/api/variables", params: { name: dup_name, type: "playbook" }, headers: bearer(api_token)
    assert_response :success
    assert_equal "playbook", response.parsed_body["type"]
  end

  test "неизвестное имя — 404; пустой name — 422; некорректный type — 422" do
    get "/api/variables", params: { name: "no-such-#{SecureRandom.hex(3)}" }, headers: bearer(api_token)
    assert_response :not_found
    assert_includes response.parsed_body["error"], "не найден"

    get "/api/variables", params: { name: "" }, headers: bearer(api_token)
    assert_response :unprocessable_entity
    assert_includes response.parsed_body["error"], "название"

    get "/api/variables", params: { name: @play.name, type: "bogus" }, headers: bearer(api_token)
    assert_response :unprocessable_entity
    assert_includes response.parsed_body["error"], "type"
  end

  test "битый YAML в содержимом плея — 422 с сообщением парсера" do
    get "/api/variables", params: { name: @broken_play.name }, headers: bearer(api_token)

    assert_response :unprocessable_entity
    assert_includes response.parsed_body["error"], "YAML"
  end

  test "без токена — 401" do
    get "/api/variables", params: { name: @play.name }
    assert_response :unauthorized
  end
end
