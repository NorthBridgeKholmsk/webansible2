require "test_helper"

# История запусков в UI: GET /runs — список с датой/временем, пользователем и
# статусом; клик по строке — страница запуска (/runs/:id). Spawn стабится как в
# run_execution_test.rb — реальный ansible-playbook не нужен.
class RunsHistoryTest < ActionDispatch::IntegrationTest
  PLAY_YAML = <<~YAML
    ---
    - name: Test play
      hosts: all
      vars:
        app_env: staging
      tasks:
        - debug: { msg: "ok" }
  YAML

  setup do
    User.find_or_create_by!(login: "admin") do |user|
      user.password = "admin"
      user.password_confirmation = "admin"
      user.role = "admin"
      user.active = true
    end

    @organization = Organization.create!(name: "org-hist-#{SecureRandom.hex(4)}")
    @play = Play.create!(name: "pl-hist-#{SecureRandom.hex(3)}", os_type: "ubuntu", content: PLAY_YAML)
    @host = Host.create!(
      name: "hist-web-1", ip: "10.6.0.21", type: "WorkStation", os_type: "Ubuntu", role: ["web"],
      organization_id: @organization.id
    )

    # Параллельные тестовые воркеры имеют общий Rails.root/tmp — изолируем по процессу.
    Run.runs_root = Rails.root.join("tmp", "ansible", "runs-test-#{Process.pid}")
    @original_spawn = RunLauncher.singleton_method(:spawn_command)
  end

  teardown do
    RunLauncher.define_singleton_method(:spawn_command, @original_spawn)
    FileUtils.rm_rf(Run.runs_root)
  end

  def login_as_admin
    post sessions_path, params: { login: "admin", password: "admin" }
  end

  # Стаб RunLauncher.spawn_command: синхронно пишет лог и код возврата.
  def stub_spawn(exit_code:)
    RunLauncher.define_singleton_method(:spawn_command) do |command, dir:, log_path:|
      File.binwrite(log_path.to_s, "done\n")
      File.write(File.join(dir.to_s, "exit_code"), exit_code.to_s)
      pid = Process.spawn("true")
      Process.wait2(pid)
      pid
    end
  end

  def post_run
    post run_path, params: { play_id: @play.id, host_ids: [@host.id.to_s] }
  end

  test "страница истории показывает запуск с датой, пользователем и статусом" do
    login_as_admin
    stub_spawn(exit_code: 0)
    post_run
    assert_response :redirect

    run = Run.last
    get run_history_path
    assert_response :success

    body = response.body
    # Ссылка на страницу запуска (проваливание в результат).
    assert_includes body, run_show_path(run)
    # Кто запустил и когда.
    assert_includes body, "admin"
    assert_includes body, run.created_at.strftime("%d.%m.%Y %H:%M")
    # Цель и статус (refresh_status! вывел завершённый запуск в succeeded).
    assert_includes body, @play.name
    assert_includes body, "Завершён успешно"
    # Пункт меню в сайдбаре.
    assert_includes body, "История запусков"
  end

  test "фильтр по статусу показывает только подходящие запуски" do
    login_as_admin
    stub_spawn(exit_code: 0)
    post_run
    ok_run = Run.last

    stub_spawn(exit_code: 2)
    post_run
    failed_run = Run.last

    get run_history_path, params: { status: "failed" }
    assert_response :success
    assert_includes response.body, run_show_path(failed_run)
    refute_includes response.body, run_show_path(ok_run)

    get run_history_path, params: { status: "succeeded" }
    assert_response :success
    assert_includes response.body, run_show_path(ok_run)
    refute_includes response.body, run_show_path(failed_run)
  end

  test "запуск с удалённой целью не роняет историю и страницу запуска" do
    login_as_admin
    # Висячий play_id: плей удалён, а запись запуска осталась (FK на plays нет).
    orphan = Run.new(status: Run::STATUS_RUNNING, play_id: 999_999)
    orphan.save(validate: false)

    get run_history_path
    assert_response :success
    assert_includes response.body, "цель удалена"

    # refresh_status! доводит такой запуск до failed через update_columns —
    # без валидации exactly_one_target (раньше save! кидал RecordInvalid → 422).
    assert_equal Run::STATUS_FAILED, orphan.reload.status

    get run_show_path(orphan)
    assert_response :success
    assert_includes response.body, "удалена"
  end

  test "без авторизации — редирект на логин" do
    get run_history_path
    assert_response :redirect
  end
end
