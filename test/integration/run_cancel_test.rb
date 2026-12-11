require "test_helper"

# Прерывание идущего запуска (Run#stop! + RunsController#cancel): SIGTERM группе
# процессов, статус cancelled, эскалация до KILL для группы, игнорирующей TERM.
# spawn стабится реальными долгими процессами в собственных группах (pgroup:true) —
# как это делает RunLauncher для ansible-playbook, — проверяется не только БД, но и
# фактическая смерть группы.
class RunCancelTest < ActionDispatch::IntegrationTest
  PLAY_YAML = <<~YAML
    ---
    - name: Test play
      hosts: all
      tasks:
        - name: Say hi
          debug:
            msg: "hello"
  YAML

  setup do
    User.find_or_create_by!(login: "admin") do |user|
      user.password = "admin"
      user.password_confirmation = "admin"
      user.role = "admin"
      user.active = true
    end
    post sessions_path, params: { login: "admin", password: "admin" }

    @organization = Organization.create!(name: "org-cancel-#{SecureRandom.hex(4)}")
    @play = Play.create!(name: "pl-cancel-#{SecureRandom.hex(3)}", os_type: "ubuntu", content: PLAY_YAML)

    # Параллельные тестовые воркеры имеют отдельные БД, но общий Rails.root/tmp —
    # изолируем файлы запусков по процессу (как в RunExecutionTest).
    Run.runs_root = Rails.root.join("tmp", "ansible", "runs-test-#{Process.pid}")
    @original_spawn = RunLauncher.singleton_method(:spawn_command)
    @spawned_pids = []
  end

  teardown do
    RunLauncher.define_singleton_method(:spawn_command, @original_spawn)
    # Убиваем процессы, оставшиеся от тестов (если тест упал до cancel).
    @spawned_pids.each { |pid| Process.kill(:KILL, -pid) rescue nil }
    FileUtils.rm_rf(Run.runs_root)
  end

  def create_host(name, ip:)
    Host.create!(
      name: name, ip: ip, type: "WorkStation", os_type: "Ubuntu", role: ["web"],
      organization_id: @organization.id
    )
  end

  # Стаб spawn_command реальным долгим процессом в собственной группе (pgroup:true) —
  # ровно как RunLauncher запускает ansible-playbook. command исполняется через /bin/sh -c.
  # Массив pid'ов — локальная переменная замыкания: ivar'ы внутри блока
  # define_singleton_method резолвятся по получателю вызова (RunLauncher), а не по self.
  def stub_spawn_live(command, log_line = "stubborn start\n")
    spawned_pids = []
    RunLauncher.define_singleton_method(:spawn_command) do |_command, dir:, log_path:|
      File.binwrite(log_path.to_s, log_line)
      pid = Process.spawn("/bin/sh", "-c", command, pgroup: true)
      spawned_pids << pid
      pid
    end
    @spawned_pids = spawned_pids
  end

  def post_run(host_ids:)
    post run_path, params: { play_id: @play.id, host_ids: host_ids }
  end

  # Ждём смерти процесса. Сборка zombie (waitpid WNOHANG) обязательна: kill(0) на
  # несобранном zombie успешно проходит, а refresh_status! собирает только в своих вызовах.
  def assert_process_dead(pid, timeout: 3)
    deadline = Time.current + timeout
    loop do
      Process.waitpid(pid, Process::WNOHANG) rescue nil
      begin
        Process.kill(0, pid)
      rescue Errno::ESRCH
        return # мёртв — ок
      end
      raise "процесс #{pid} всё ещё жив" if Time.current > deadline

      sleep 0.1
    end
  end

  test "отмена останавливает идущий run и помечает его cancelled" do
    h1 = create_host("web-cancel-1", ip: "10.5.1.11")
    stub_spawn_live("sleep 30")

    post_run(host_ids: [h1.id.to_s])
    assert_response :redirect
    run = Run.last
    assert_equal Run::STATUS_RUNNING, run.reload.status
    pid = File.read(run.pid_path).strip.to_i

    # Кнопка «Прервать» видна на странице идущего запуска.
    get "/runs/#{run.id}"
    assert_match "run-cancel-form", @response.body

    post run_cancel_path(run)
    assert_redirected_to run_show_path(run)
    follow_redirect!
    assert_match "Запуск прерван", @response.body # flash notice

    run.reload
    assert_equal Run::STATUS_CANCELLED, run.status
    refute_nil run.finished_at

    # Группа процессов мертва (TERM всей группе).
    assert_process_dead(pid)

    # Output-эндпоинт отдаёт cancelled и не перезаписывает его на failed
    # («мёртв без маркера exit_code»): терминальные статусы липкие.
    get "/runs/#{run.id}/output", params: { after: 0 }
    data = JSON.parse(@response.body)
    assert_equal "cancelled", data["status"]
    assert_equal Run::STATUS_CANCELLED, run.reload.status

    # Кнопка «Прервать» на странице больше не рендерится.
    get "/runs/#{run.id}"
    refute_match "run-cancel-form", @response.body
  end

  test "отмена уже завершённого run отклоняется" do
    h1 = create_host("web-cancel-2", ip: "10.5.1.12")
    # Стаб, сразу пишущий маркер exit_code (как завершившийся ansible-playbook).
    RunLauncher.define_singleton_method(:spawn_command) do |_command, dir:, log_path:|
      File.binwrite(log_path.to_s, "done\n")
      File.write(File.join(dir.to_s, "exit_code"), "0")
      pid = Process.spawn("true")
      Process.wait2(pid)
      pid
    end

    post_run(host_ids: [h1.id.to_s])
    run = Run.last
    get "/runs/#{run.id}/output", params: { after: 0 } # выводим succeeded
    assert_equal Run::STATUS_SUCCEEDED, run.reload.status

    post run_cancel_path(run)
    follow_redirect!
    assert_match "Запуск уже завершён", @response.body
    assert_equal Run::STATUS_SUCCEEDED, run.reload.status
  end

  test "группа, игнорирующая SIGTERM, догоняется KILL'ом в refresh_status!" do
    h1 = create_host("web-cancel-3", ip: "10.5.1.13")
    # sh игнорирует TERM (sleep внутри группы от TERM умирает, но лидер живёт).
    stub_spawn_live('trap "" TERM; sleep 30')

    post_run(host_ids: [h1.id.to_s])
    run = Run.last
    pid = File.read(run.pid_path).strip.to_i

    post run_cancel_path(run)
    assert_equal Run::STATUS_CANCELLED, run.reload.status

    # Лидер пережил TERM.
    sleep 0.3
    Process.waitpid(pid, Process::WNOHANG) rescue nil
    Process.kill(0, pid) # не должно бросать — ещё жив

    # Следующий вывод статуса (output-эндпоинт → refresh_status!) догоняет KILL'ом.
    get "/runs/#{run.id}/output", params: { after: 0 }
    data = JSON.parse(@response.body)
    assert_equal "cancelled", data["status"]
    assert_process_dead(pid)
  end

  # Регрессия CSRF: в production protect_from_forgery включён (в test-окружении
  # выключен), а форма «Прервать» — обычный <form>, не form_with. Без скрытого
  # поля authenticity_token POST отклонялся с 422 InvalidAuthenticityToken —
  # кнопка «не работала». Проверяем: токен в форме есть, POST без токена
  # отклоняется, POST с токеном из формы проходит и отменяет запуск.
  test "форма отмены содержит CSRF-токен; POST без него отклоняется, с ним — проходит" do
    h1 = create_host("web-cancel-4", ip: "10.5.1.14")
    stub_spawn_live("sleep 30")

    post_run(host_ids: [h1.id.to_s])
    run = Run.last

    get "/runs/#{run.id}"
    token = @response.body[/name="authenticity_token"[^>]*value="([^"]+)"/, 1]
    refute_nil token, "в форме отмены нет скрытого поля authenticity_token"
    refute_empty token

    # Включаем forgery-проверку как в production и проверяем оба поведения.
    begin
      ActionController::Base.allow_forgery_protection = true

      assert_raises ActionController::InvalidAuthenticityToken do
        post run_cancel_path(run)
      end

      post run_cancel_path(run), params: { authenticity_token: token }
      assert_redirected_to run_show_path(run)
    ensure
      ActionController::Base.allow_forgery_protection = false
    end

    assert_equal Run::STATUS_CANCELLED, run.reload.status
  end

end
