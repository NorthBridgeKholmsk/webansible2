require "test_helper"
require "base64"

# Запуск плейбука: сборка multi-OS YAML (PlaybookAssembler), OS-группы в
# инвентаре, Run.playbook_id и проверка покрытия хостов по ОС. Spawn стабится
# как в run_execution_test.rb — реальный ansible-playbook не нужен.
class PlaybookRunTest < ActionDispatch::IntegrationTest
  PLAY_LINUX = <<~YAML
    ---
    - name: Linux play
      hosts: all
      vars:
        linux_var: lv
      tasks:
        - debug: { msg: "linux" }
  YAML

  PLAY_WINBOX = <<~YAML
    ---
    - name: Winbox play
      hosts: all
      vars:
        win_var: wv
      tasks:
        - debug: { msg: "winbox" }
  YAML

  setup do
    User.find_or_create_by!(login: "admin") do |user|
      user.password = "admin"
      user.password_confirmation = "admin"
      user.role = "admin"
      user.active = true
    end
    post sessions_path, params: { login: "admin", password: "admin" }

    @organization = Organization.create!(name: "org-pbrun-#{SecureRandom.hex(4)}")
    @linux_play = Play.create!(name: "pbr-linux-#{SecureRandom.hex(3)}", os_type: "linux_hosts", content: PLAY_LINUX)
    @winbox_play = Play.create!(name: "pbr-win-#{SecureRandom.hex(3)}", os_type: "winbox", content: PLAY_WINBOX)

    @playbook = Playbook.create!(name: "pb-run-#{SecureRandom.hex(3)}")
    linux_section = @playbook.sections.create!(os_type: "linux_hosts")
    winbox_section = @playbook.sections.create!(os_type: "winbox")
    linux_section.section_plays.create!(play: @linux_play, position: 0)
    winbox_section.section_plays.create!(play: @winbox_play, position: 0)

    # Параллельные тестовые воркеры имеют отдельные БД, но общий Rails.root/tmp.
    Run.runs_root = Rails.root.join("tmp", "ansible", "runs-test-#{Process.pid}")
    @original_spawn = RunLauncher.singleton_method(:spawn_command)
  end

  teardown do
    RunLauncher.define_singleton_method(:spawn_command, @original_spawn)
    FileUtils.rm_rf(Run.runs_root)
  end

  def create_host(name, ip:, os_type:)
    Host.create!(
      name: name, ip: ip, type: "WorkStation", os_type: os_type, role: ["web"],
      organization_id: @organization.id
    )
  end

  # Стаб RunLauncher.spawn_command: синхронно пишет лог и код возврата.
  def stub_spawn(exit_code: 0, log_lines: [])
    commands = []
    RunLauncher.define_singleton_method(:spawn_command) do |command, dir:, log_path:|
      commands << command
      File.binwrite(log_path.to_s, log_lines.join("\n") + "\n")
      File.write(File.join(dir.to_s, "exit_code"), exit_code.to_s)
      pid = Process.spawn("true")
      Process.wait2(pid)
      pid
    end
    commands
  end

  test "запуск плейбука: собранный YAML, OS-группы инвентаря, Run.playbook_id" do
    h_linux = create_host("pbr-linux-1", ip: "10.6.0.11", os_type: "linux_hosts")
    h_win = create_host("pbr-win-1", ip: "10.6.0.12", os_type: "winbox")

    stub_spawn(exit_code: 0, log_lines: ["PLAY [linux_hosts] *****"])

    post run_path, params: { playbook_id: @playbook.id, host_ids: [h_linux.id.to_s, h_win.id.to_s], variables: {} }
    assert_response :redirect

    run = Run.last
    refute_nil run
    assert_equal @playbook.id, run.playbook_id
    assert_nil run.play_id

    dir = run.run_dir
    docs = YAML.safe_load(File.read(dir.join("play.yml")))
    # Оба плея на месте, hosts переопределён ОС ветвления.
    assert_equal ["Linux play", "Winbox play"], docs.map { |d| d["name"] }
    assert_equal %w[linux_hosts winbox], docs.map { |d| d["hosts"] }

    inventory = YAML.safe_load(File.read(dir.join("inventory.yml")))
    # Хосты остаются в all.hosts (совместимость с «hosts: all») и дублируются
    # в children-группы по ОС.
    assert_includes inventory["all"]["hosts"].keys, h_linux.name
    assert_includes inventory["all"]["hosts"].keys, h_win.name
    children = inventory["all"]["children"]
    refute_nil children
    assert_equal [h_linux.name], children["linux_hosts"]["hosts"].keys
    assert_equal [h_win.name], children["winbox"]["hosts"].keys

    follow_redirect!
    assert_response :success
    # Страница запуска показывает плейбук, а не плей.
    assert_match(@playbook.name, @response.body)
  end

  test "ни один хост не совпадает по ОС с ветвлением — ошибка без создания Run" do
    h_other = create_host("pbr-other-1", ip: "10.6.0.13", os_type: "solaris")

    stub_spawn(exit_code: 0, log_lines: [])

    post run_path, params: { playbook_id: @playbook.id, host_ids: [h_other.id.to_s] }
    assert_response :unprocessable_entity
    assert_match(/ОС/, @response.body)
    # Ошибка про хосты — мастер открывается на шаге 3.
    assert_match(/data-error-step="3"/, @response.body)
    # Выбор хоста восстановлен в перерисованной форме (чекбокс отмечен).
    assert_match(%r{id="run-host-#{h_other.id}"[^>]*checked}, @response.body)
    assert_nil Run.last
  end

  test "endpoint /run/variables?playbook_id — объединение переменных и сводка ветвлений" do
    get run_variables_path, params: { playbook_id: @playbook.id }
    assert_response :success
    data = JSON.parse(@response.body)
    assert_equal %w[linux_var win_var], data["variables"].map { |v| v["name"] }
    os_list = data["sections"].map { |s| s["os"] }
    assert_includes os_list, "linux_hosts"
    assert_includes os_list, "winbox"

    get run_variables_path, params: { playbook_id: 999_999 }
    assert_response :not_found
  end

  test "список из vars: плея — структура в /run/variables и YAML-список в vars.yml" do
    list_play = Play.create!(name: "pbr-list-#{SecureRandom.hex(3)}", os_type: "linux_hosts", content: <<~YAML)
      ---
      - name: List play
        hosts: all
        vars:
          apt_direct_hosts:
            - localhost
            - 127.0.0.1
        tasks:
          - debug: { msg: "list" }
    YAML

    pb = Playbook.create!(name: "pb-list-#{SecureRandom.hex(3)}")
    section = pb.sections.create!(os_type: "linux_hosts")
    section.section_plays.create!(play: list_play, position: 0)

    # (a) Эндпоинт отдаёт структуру (JSON-массив), а не строку '["localhost", ...]'.
    get run_variables_path, params: { playbook_id: pb.id }
    assert_response :success
    data = JSON.parse(@response.body)
    entry = data["variables"].find { |v| v["name"] == "apt_direct_hosts" }
    refute_nil entry
    assert_equal %w[localhost 127.0.0.1], entry["value"]

    # (b) GUI шлёт структуру в скрытом поле raw_value — vars.yml получает настоящий список.
    h_linux = create_host("pbr-list-1", ip: "10.6.0.21", os_type: "linux_hosts")
    stub_spawn(exit_code: 0, log_lines: ["ok"])

    post run_path, params: {
      playbook_id: pb.id,
      host_ids: [h_linux.id.to_s],
      variables: { "0" => { name: "apt_direct_hosts", value: "localhost, 127.0.0.1", raw_value: %w[localhost 127.0.0.1].to_json } }
    }
    assert_response :redirect

    run = Run.last
    refute_nil run
    vars = YAML.safe_load(File.read(run.run_dir.join("vars.yml")))
    # Настоящий список, а не строка '["localhost", "127.0.0.1"]'.
    assert_equal %w[localhost 127.0.0.1], vars["apt_direct_hosts"]
  end

  test "/run/variables с включёнными плеями отдаёт только их переменные и список плеев" do
    sp_linux = @playbook.sections.find { |s| s.os_type == "linux_hosts" }.section_plays.first

    get run_variables_path, params: { playbook_id: @playbook.id, included_section_play_ids: [sp_linux.id.to_s] }
    assert_response :success
    data = JSON.parse(@response.body)
    # Только переменная включённого (linux) плея.
    assert_equal ["linux_var"], data["variables"].map { |v| v["name"] }
    # Секции несут список плеев для чеклиста выбора.
    linux_sec = data["sections"].find { |s| s["os"] == "linux_hosts" }
    refute_nil linux_sec
    assert_equal [sp_linux.id], linux_sec["items"].map { |i| i["id"] }
  end

  test "запуск плейбука с подмножеством плеев: только включённые в YAML, снапшот исключённых" do
    h_linux = create_host("pbr-sub-1", ip: "10.6.1.11", os_type: "linux_hosts")
    sp_linux = @playbook.sections.find { |s| s.os_type == "linux_hosts" }.section_plays.first

    stub_spawn(exit_code: 0, log_lines: ["ok"])

    # Включаем только linux-плей (winbox снят с галки): sentinel + выбранный id.
    post run_path, params: {
      playbook_id: @playbook.id,
      host_ids: [h_linux.id.to_s],
      included_section_play_ids: ["", sp_linux.id.to_s],
      variables: {}
    }
    assert_response :redirect

    run = Run.last
    refute_nil run
    docs = YAML.safe_load(File.read(run.run_dir.join("play.yml")))
    assert_equal ["Linux play"], docs.map { |d| d["name"] }

    # Снапшот исключённых: winbox-плей.
    assert_equal [{ "os" => "winbox", "play" => @winbox_play.name }], Array(run.excluded_plays)

    follow_redirect!
    assert_response :success
    assert_match(/Исключённые плеи/, @response.body)
    assert_match(@winbox_play.name, @response.body)
  end

  test "запуск плейбука без чеклиста — все плеи, снапшот исключённых пуст" do
    h_linux = create_host("pbr-full-1", ip: "10.6.2.11", os_type: "linux_hosts")
    h_win = create_host("pbr-full-2", ip: "10.6.2.12", os_type: "winbox")

    stub_spawn(exit_code: 0, log_lines: ["ok"])

    post run_path, params: { playbook_id: @playbook.id, host_ids: [h_linux.id.to_s, h_win.id.to_s], variables: {} }
    assert_response :redirect

    run = Run.last
    refute_nil run
    docs = YAML.safe_load(File.read(run.run_dir.join("play.yml")))
    assert_equal ["Linux play", "Winbox play"], docs.map { |d| d["name"] }
    assert_empty Array(run.excluded_plays)
  end

  test "все галки сняты (только sentinel) — ошибка «выберите хотя бы один плей»" do
    h_linux = create_host("pbr-none-1", ip: "10.6.3.11", os_type: "linux_hosts")

    stub_spawn(exit_code: 0, log_lines: [])

    post run_path, params: {
      playbook_id: @playbook.id,
      host_ids: [h_linux.id.to_s],
      included_section_play_ids: [""], # только sentinel — все плеи сняты
      variables: {}
    }
    assert_response :unprocessable_entity
    assert_match(/хотя бы один плей/, @response.body)
    # Ошибка про плеи — мастер открывается на шаге 1.
    assert_match(/data-error-step="1"/, @response.body)
    assert_nil Run.last
  end

  test "форма запуска — мастер из трёх шагов с кнопками «Назад»/«Далее»" do
    get run_path
    assert_response :success
    assert_match(/id="run-wizard"/, @response.body)
    (1..3).each { |n| assert_match(Regexp.new("id=\"run-step-#{n}\""), @response.body) }
    # По умолчанию активен шаг 1: «Назад» скрыт, «Далее» виден, «Запуск» — сабмит, скрыт.
    assert_match(/id="run-prev"[^>]*d-none[^>]*>Назад</, @response.body)
    assert_match(/id="run-next" class="btn btn-primary">Далее</, @response.body)
    assert_match(/value="Запуск" class="btn btn-success d-none" id="run-submit"/, @response.body)
  end
end
