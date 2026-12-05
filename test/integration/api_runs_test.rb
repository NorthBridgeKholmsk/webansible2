require "test_helper"

# Запуск плея/плейбука через JSON API: POST /api/runs (блокирующий вызов,
# возвращает вывод выполнения) и GET /api/runs/:id. Spawn стабится как в
# run_execution_test.rb — реальный ansible-playbook не нужен; runs_root
# изолирован по процессу (параллельные воркеры делят Rails.root/tmp).
class ApiRunsTest < ActionDispatch::IntegrationTest
  PLAY_YAML = <<~YAML
    ---
    - name: Test play
      hosts: all
      vars:
        app_env: staging
      tasks:
        - name: Say hi
          debug:
            msg: "hello from ansible"
  YAML

  WIN_PLAY_YAML = <<~YAML
    ---
    - name: Winbox play
      hosts: all
      tasks:
        - debug: { msg: "winbox" }
  YAML

  setup do
    @user = User.create!(login: "api-run-#{SecureRandom.hex(3)}", password: "secret123", role: "editor")
    @user.update!(api_enabled: true)

    @organization = Organization.create!(name: "org-apirun-#{SecureRandom.hex(4)}")
    @play = Play.create!(name: "apirun-play-#{SecureRandom.hex(3)}", os_type: "ubuntu", content: PLAY_YAML)
    @win_play = Play.create!(name: "apirun-win-#{SecureRandom.hex(3)}", os_type: "winbox", content: WIN_PLAY_YAML)

    # Плейбук с двумя ветвлениями; хост должен совпадать по ОС с непустым.
    @playbook = Playbook.create!(name: "apirun-pb-#{SecureRandom.hex(3)}")
    linux_section = @playbook.sections.create!(os_type: "linux_hosts")
    winbox_section = @playbook.sections.create!(os_type: "winbox")
    linux_section.section_plays.create!(play: @play, position: 0)
    winbox_section.section_plays.create!(play: @win_play, position: 0)

    Run.runs_root = Rails.root.join("tmp", "ansible", "runs-test-#{Process.pid}")
    @original_spawn = RunLauncher.singleton_method(:spawn_command)
  end

  teardown do
    RunLauncher.define_singleton_method(:spawn_command, @original_spawn)
    FileUtils.rm_rf(Run.runs_root)
  end

  def api_token
    post "/api/login", params: { login: @user.login, password: "secret123" }, as: :json
    response.parsed_body["token"]
  end

  def bearer(token)
    { "Authorization" => "Bearer #{token}" }
  end

  # Стаб RunLauncher.spawn_command: синхронно пишет лог и код возврата, поэтому
  # блокирующий POST /api/runs сразу доходит до терминального статуса.
  def stub_spawn(exit_code:, log_lines:)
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

  def create_host(name, ip:, os_type: "Ubuntu")
    Host.create!(
      name: name, ip: ip, type: "WorkStation", os_type: os_type, role: ["web"],
      organization_id: @organization.id
    )
  end

  test "запуск плея по имени возвращает вывод выполнения" do
    host = create_host("apirun-web-1", ip: "10.7.0.11")
    commands = stub_spawn(exit_code: 0, log_lines: ["PLAY [all] *****", "ok: [apirun-web-1] => changed"])

    post "/api/runs", params: {
      name: @play.name, host: host.name,
      variables: { "app_env" => "prod", "list_var" => %w[a b], "nested" => { "k" => 1 } }
    }, as: :json, headers: bearer(api_token)

    assert_response :success
    body = response.parsed_body
    assert_equal "succeeded", body["status"]
    assert_equal 0, body["exit_code"]
    assert_includes body["output"], "ok: [apirun-web-1] => changed"

    run = Run.find(body["run_id"])
    assert_equal @play.id, run.play_id
    assert_nil run.playbook_id
    assert_equal @user.id, run.user_id
    assert_equal [{ "name" => host.name, "ip" => host.ip }], run.hosts_snapshot

    # Переопределения ушли в extra-vars: структурой (скаляры/массивы/хэши).
    vars = YAML.safe_load(File.read(run.run_dir.join("vars.yml")))
    assert_equal({ "app_env" => "prod", "list_var" => %w[a b], "nested" => { "k" => 1 } }, vars)
    assert_match(/-e @vars\.yml/, commands.last)

    # Содержимое плея — как есть.
    assert_equal @play.content, File.read(run.run_dir.join("play.yml"))
  end

  test "запуск плейбука: собранный multi-OS YAML и OS-группы инвентаря" do
    host = create_host("apirun-linux-1", ip: "10.7.0.12", os_type: "linux_hosts")
    stub_spawn(exit_code: 0, log_lines: ["PLAY [linux_hosts] *****"])

    post "/api/runs", params: { name: @playbook.name, host: host.name }, as: :json, headers: bearer(api_token)

    assert_response :success
    body = response.parsed_body
    assert_equal "succeeded", body["status"]

    run = Run.find(body["run_id"])
    assert_equal @playbook.id, run.playbook_id
    assert_nil run.play_id

    play_yaml = File.read(run.run_dir.join("play.yml"))
    assert_match(/hosts: linux_hosts/, play_yaml)
    assert_match(/hosts: winbox/, play_yaml)

    inventory = YAML.safe_load(File.read(run.run_dir.join("inventory.yml")))
    assert_includes inventory["all"]["children"]["linux_hosts"]["hosts"].keys, host.name
  end

  test "ненулевой код возврата — failed с выводом (HTTP 200)" do
    host = create_host("apirun-web-2", ip: "10.7.0.13")
    stub_spawn(exit_code: 2, log_lines: ["fatal: [apirun-web-2] => FAILED"])

    post "/api/runs", params: { name: @play.name, host: host.name }, as: :json, headers: bearer(api_token)

    assert_response :success
    body = response.parsed_body
    assert_equal "failed", body["status"]
    assert_equal 2, body["exit_code"]
    assert_includes body["output"], "FAILED"
  end

  test "плей и плейбук с одним именем: без type — 409, с type — запускается нужный" do
    dup_name = "apirun-dup-#{SecureRandom.hex(3)}"
    Play.create!(name: dup_name, os_type: "ubuntu", content: PLAY_YAML)
    dup_pb = Playbook.create!(name: dup_name)
    section = dup_pb.sections.create!(os_type: "linux_hosts")
    section.section_plays.create!(play: @win_play, position: 0)

    host = create_host("apirun-dup-1", ip: "10.7.0.14", os_type: "linux_hosts")
    stub_spawn(exit_code: 0, log_lines: ["ok"])

    post "/api/runs", params: { name: dup_name, host: host.name }, as: :json, headers: bearer(api_token)
    assert_response :conflict
    assert_includes response.parsed_body["error"], "type"

    post "/api/runs", params: { name: dup_name, host: host.name, type: "play" }, as: :json, headers: bearer(api_token)
    assert_response :success
    run = Run.find(response.parsed_body["run_id"])
    refute_nil run.play_id
    assert_nil run.playbook_id

    post "/api/runs", params: { name: dup_name, host: host.name, type: "playbook" }, as: :json, headers: bearer(api_token)
    assert_response :success
    run = Run.find(response.parsed_body["run_id"])
    assert_equal dup_pb.id, run.playbook_id
  end

  test "неизвестное имя — 404; неизвестный хост — 404" do
    host = create_host("apirun-web-3", ip: "10.7.0.15")
    stub_spawn(exit_code: 0, log_lines: ["ok"])

    post "/api/runs", params: { name: "no-such-play-#{SecureRandom.hex(3)}", host: host.name }, as: :json, headers: bearer(api_token)
    assert_response :not_found
    assert_includes response.parsed_body["error"], "не найден"

    post "/api/runs", params: { name: @play.name, host: "ghost-host-#{SecureRandom.hex(3)}" }, as: :json, headers: bearer(api_token)
    assert_response :not_found
    assert_includes response.parsed_body["error"], "Хост «ghost-host"
  end

  test "пустые name/host — 422; variables не объект — 422" do
    host = create_host("apirun-web-4", ip: "10.7.0.16")
    stub_spawn(exit_code: 0, log_lines: ["ok"])

    post "/api/runs", params: { name: "", host: host.name }, as: :json, headers: bearer(api_token)
    assert_response :unprocessable_entity
    assert_includes response.parsed_body["error"], "название"

    post "/api/runs", params: { name: @play.name, host: "" }, as: :json, headers: bearer(api_token)
    assert_response :unprocessable_entity
    assert_includes response.parsed_body["error"], "хоста"

    post "/api/runs", params: { name: @play.name, host: host.name, variables: ["app_env"] }, as: :json, headers: bearer(api_token)
    assert_response :unprocessable_entity
    assert_includes response.parsed_body["error"], "объектом"
  end

  test "плейбук: хост не подходит по ОС — 422" do
    host = create_host("apirun-web-5", ip: "10.7.0.17") # Ubuntu, а ветвления linux_hosts/winbox
    stub_spawn(exit_code: 0, log_lines: ["ok"])

    post "/api/runs", params: { name: @playbook.name, host: host.name }, as: :json, headers: bearer(api_token)

    assert_response :unprocessable_entity
    assert_includes response.parsed_body["error"], "ОС"
  end

  test "GET /api/runs/:id отдаёт статус и вывод; неизвестный id — 404" do
    host = create_host("apirun-web-6", ip: "10.7.0.18")
    stub_spawn(exit_code: 0, log_lines: ["done"])

    post "/api/runs", params: { name: @play.name, host: host.name }, as: :json, headers: bearer(api_token)
    run_id = response.parsed_body["run_id"]

    get "/api/runs/#{run_id}", headers: bearer(api_token)
    assert_response :success
    body = response.parsed_body
    assert_equal run_id, body["run_id"]
    assert_equal "succeeded", body["status"]
    assert_includes body["output"], "done"

    get "/api/runs/999999", headers: bearer(api_token)
    assert_response :not_found
  end

  test "без токена — 401" do
    post "/api/runs", params: { name: @play.name, host: "any" }, as: :json
    assert_response :unauthorized
  end
end

