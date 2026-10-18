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
end
