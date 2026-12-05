# Запуск плея на наборе хостов.
#
# Сам процесс запускается отсоединённо от Puma (см. RunLauncher):
# ansible-playbook работает в собственном процессе-группе, вывод идёт на диск
# (tmp/ansible/runs/<id>/log.txt), код возврата — в файл exit_code. Поэтому
# live-вывод через polling переживает рестарты/перезагрузки Puma, а статус
# выводится из состояния на диске (refresh_status!).
class Run < ApplicationRecord
  STATUS_PENDING = "pending"
  STATUS_RUNNING = "running"
  STATUS_SUCCEEDED = "succeeded"
  STATUS_FAILED = "failed"
  # Прерван пользователем (кнопка «Прервать»): в отличие от failed — не сбой,
  # а намеренная остановка. runs.status — строковый столбец, миграция не нужна.
  STATUS_CANCELLED = "cancelled"

  STATUSES = [STATUS_PENDING, STATUS_RUNNING, STATUS_SUCCEEDED, STATUS_FAILED, STATUS_CANCELLED].freeze
  TERMINAL_STATUSES = [STATUS_SUCCEEDED, STATUS_FAILED, STATUS_CANCELLED].freeze

  # Запуск относится либо к плею, либо к плейбуку (ровно одному — валидация ниже).
  belongs_to :play, optional: true
  belongs_to :playbook, optional: true
  belongs_to :user, optional: true

  serialize :hosts_snapshot, coder: JSON
  serialize :variables, coder: JSON
  # Снапшот плеев, исключённых из запуска плейбука (см. RunsController#create):
  # [{"os" => <os_type ветвления>, "play" => <имя плея>}, ...]. Пусто для play-run.
  serialize :excluded_plays, coder: JSON

  validates :status, inclusion: { in: STATUSES }
  validate :exactly_one_target

  class << self
    # Корневой каталог файлов запусков. Переопределяемый (например, на
    # отдельный каталог в каждом воркере параллельных тестов).
    def runs_root
      @runs_root ||= Rails.root.join("tmp", "ansible", "runs")
    end

    attr_writer :runs_root
  end

  def run_dir
    self.class.runs_root.join(id.to_s)
  end

  def log_path
    run_dir.join("log.txt")
  end

  def exit_code_path
    run_dir.join("exit_code")
  end

  def pid_path
    run_dir.join("pid")
  end

  # Новый вывод начиная с байта `from`: [чанк, полный размер файла].
  # Если лога ещё нет (процесс не стартовал) — пустой чанк.
  def read_output(from = 0)
    return ["", 0] unless File.exist?(log_path)

    size = File.size(log_path)
    from = [from.to_i, 0].max
    return ["", size] if from >= size

    [File.binread(log_path, nil, from), size]
  end

  # Статус выводится из маркера exit_code и живости PID:
  #   - есть файл exit_code -> 0 это succeeded, иначе failed;
  #   - процесс жив          -> running;
  #   - мёртв без маркера    -> failed (убит/упал).
  def refresh_status!
    # Собираем завершившийся дочерний процесс (zombie), если он есть:
    # waitpid(WNOHANG) не блокируется — для живого процесса возвращает nil,
    # для вышедшего забирает его статус. Без этого zombie висят под Puma, а
    # kill(0) на них успешно проходит, и «завершённый» запуск выглядит живым.
    if File.exist?(pid_path)
      Process.waitpid(File.read(pid_path).strip.to_i, Process::WNOHANG) rescue nil
    end

    # Прерванный (stop!) запуск, который пережил SIGTERM — догоняем SIGKILL'ом
    # всей группе. Срабатывает при следующем выводе статуса: пока открыта страница,
    # это поллинг каждые 700 мс; после рестарта Puma — первая загрузка страницы.
    if status == STATUS_CANCELLED && File.exist?(pid_path) && pid_alive?
      Process.kill(:KILL, -File.read(pid_path).strip.to_i) rescue nil
    end

    # Терминальные статусы «липкие»: вывод из маркеров их не перезаписывает —
    # иначе в гонке (ansible успел записать exit_code в тот же миг, когда пришёл
    # TERM) прерванный run мог бы переключиться на «Завершён успешно».
    return if TERMINAL_STATUSES.include?(status)

    if File.exist?(exit_code_path)
      code = File.read(exit_code_path).strip.to_i
      self.status = code.zero? ? STATUS_SUCCEEDED : STATUS_FAILED
      self.exit_code ||= code
      self.finished_at ||= Time.current
    elsif pid_alive?
      self.status = STATUS_RUNNING if status == STATUS_PENDING
      self.started_at ||= Time.current
    else
      # Дошли сюда только pending/running (терминальные выше отфильтрованы):
      # процесс мёртв без маркера exit_code — убит или упал.
      self.status = STATUS_FAILED
      self.finished_at ||= Time.current
    end
    # Сохраняем через update_columns, а не save!: статус — синхронизация с
    # состоянием на диске и не должна зависеть от валидации exactly_one_target.
    # У старых запусков цель могла быть удалена (FK на plays нет, play_id
    # остаётся «висячим»): save! кидал RecordInvalid и ронял GET /runs (422)
    # для всей истории. Тот же приём, что в stop!.
    # changes хранит пары [старое_значение, новое] — берём только новые.
    sync = changes.slice("status", "exit_code", "finished_at", "started_at").transform_values(&:last)
    update_columns(sync) unless sync.empty?
  end

  # Прерывание запуска: SIGTERM всей группе процессов (RunLauncher стартовал её
  # с pgroup:true, поэтому pgid == pid) и статус cancelled. Задачи, уже идущие на
  # хостах, остановить нельзя — ansible не умеет откат; мы убиваем только локальную
  # группу: sh + ansible-playbook + ssh-клиенты. Если группа переживёт TERM,
  # refresh_status! догонит её SIGKILL'ом при следующем выводе статуса.
  # Возвращает false, если запуск уже завершён (повторный клик по кнопке).
  def stop!
    return false unless [STATUS_PENDING, STATUS_RUNNING].include?(status)

    if File.exist?(pid_path)
      Process.kill(:TERM, -File.read(pid_path).strip.to_i) rescue nil # ESRCH — уже умер
    end
    update_columns(status: STATUS_CANCELLED, finished_at: Time.current)
    true
  end

  private

  # Ровно один объект запуска: плей ИЛИ плейбук.
  def exactly_one_target
    if [play, playbook].compact.size != 1
      errors.add(:base, "Укажите плей или плейбук")
    end
  end

  def pid_alive?
    raw = File.exist?(pid_path) ? File.read(pid_path).strip : ""
    return false if raw.empty?

    Process.kill(0, raw.to_i)
    true
  rescue Errno::ESRCH
    false
  rescue Errno::EPERM
    # Процесс существует, но принадлежит другому пользователю — считаем живым.
    true
  end
end
