# Запуск плея или плейбука через JSON API.
#
# POST /api/runs — создаёт Run тем же путём, что и UI (RunsController#create +
# RunLauncher), и блокирует запрос до завершения ansible-playbook (лимит
# WAIT_LIMIT), возвращая полный вывод лога. Запуск идёт отсоединённым процессом,
# поэтому переживает рестарты Puma: если ожидание прервалось или исчерпан лимит,
# run продолжает жить на диске, а его статус и вывод добираются через
# GET /api/runs/:id.
class Api::RunsController < Api::BaseController
  # Сколько ждать завершения запуска перед тем как вернуть промежуточное состояние (202).
  # 4 часа — по запросу пользователя 13.12.2026 (ранее 30 мин): тяжёлые плейбуки
  # (восстановления) могут идти дольше, блокирующий запрос не должен обрываться.
  WAIT_LIMIT = 4 * 60 * 60
  POLL_INTERVAL = 1.0

  # POST /api/runs — запуск по имени плея/плейбука на одном хосте.
  #
  # Тело запроса:
  #   name      — название плея или плейбука (обязательно);
  #   host      — имя хоста из инвентаря, точное совпадение (обязательно);
  #   variables — объект {"имя": значение}; уходит в extra-vars (-e @vars.yml),
  #               наивысший приоритет в ansible: переопределяет переменные
  #               плея/плейбука, хоста и организации (необязательно);
  #   type      — "play" или "playbook", уточнение при одинаковых именах
  #               (необязательно).
  def create
    name = params[:name].to_s.strip
    host_name = params[:host].to_s.strip

    render json: { error: "Укажите название плея или плейбука (name)" }, status: :unprocessable_entity and return if name.empty?
    render json: { error: "Укажите имя хоста (host)" }, status: :unprocessable_entity and return if host_name.empty?

    form_vars, vars_error = parse_variables
    render json: { error: vars_error }, status: :unprocessable_entity and return if vars_error

    return unless resolve_target(name)

    host = Host.find_by(name: host_name)
    render json: { error: "Хост «#{host_name}» не найден" }, status: :not_found and return if host.nil?

    content, assembly_error = build_content
    render json: { error: assembly_error }, status: :unprocessable_entity and return if assembly_error

    return unless check_host_os(host)

    host_vars = RunVariables.for_host(host)
    run_attrs = {
      user: current_api_user,
      status: Run::STATUS_PENDING,
      hosts_snapshot: [{ "name" => host.name, "ip" => host.ip }],
      variables: { "form" => form_vars, "hosts" => { host.name => host_vars } }
    }
    run_attrs[@playbook ? :playbook : :play] = @playbook || @play

    run = Run.create!(run_attrs)

    begin
      RunLauncher.launch(run, content: content, hosts: [[host.name, host_vars, host.os_type]], form_vars: form_vars)
    rescue StandardError => e
      # Процесс не стартовал — помечаем запуск провалившимся (как в UI).
      run.update_columns(status: Run::STATUS_FAILED, finished_at: Time.current)
      Rails.logger.error("API run ##{run.id} launch failed: #{e.message}")
      render json: { error: "Не удалось запустить ansible-playbook: #{e.message}" }, status: :unprocessable_entity and return
    end

    wait_for_completion(run)
    if Run::TERMINAL_STATUSES.include?(run.status)
      # Завершился (succeeded/failed) — полный вывод выполнения.
      render json: run_payload(run), status: :ok
    else
      # Лимит ожидания исчерпан, запуск продолжается: клиент опрашивает GET /api/runs/:id.
      render json: run_payload(run), status: :accepted
    end
  end

  # GET /api/runs/:id — текущий статус и вывод запуска (полный лог на данный момент).
  def show
    run = Run.find_by(id: params[:id])
    render json: { error: "Запуск не найден" }, status: :not_found and return if run.nil?

    run.refresh_status!
    render json: run_payload(run)
  end

  private

  # [hash, error]. Переменные запуска из JSON-объекта; значения могут быть
  # любыми (скаляры/массивы/хэши) — в YAML extra-vars они уходят структурой.
  # Значения нормализуются в обычные Hash/Array: обёртки Parameters/HWIA не
  # сериализуются JSON-кодером снапшота Run#variables.
  def parse_variables
    raw = params[:variables]
    return [{}, nil] unless raw.present?

    vars = raw.is_a?(ActionController::Parameters) ? raw.to_unsafe_h : raw
    return [nil, 'Переменные (variables) должны быть объектом вида {"имя": значение}'] unless vars.is_a?(Hash)

    [normalize_vars(vars), nil]
  end

  # Рекурсивно в обёртках Parameters/HashWithIndifferentAccess -> обычные Hash/Array.
  def normalize_vars(value)
    case value
    when Hash then value.each_with_object({}) { |(k, v), h| h[k.to_s] = normalize_vars(v) }
    when Array then value.map { |v| normalize_vars(v) }
    else value
    end
  end

  # [content, error]. Плей — содержимое как есть; плейбук — сборка всех ветвлений
  # (PlaybookAssembler), без исключений отдельных плеев.
  def build_content
    if @playbook
      begin
        [PlaybookAssembler.assemble(@playbook), nil]
      rescue PlaybookAssembler::AssemblyError => e
        [nil, e.message]
      end
    else
      [@play.content, nil]
    end
  end

  # Плейбук: хост должен совпадать по ОС с непустым ветвлением (как в UI),
  # иначе все plays останутся без хостов. Для плея — всегда true.
  def check_host_os(host)
    return true unless @playbook

    section_os = @playbook.sections.select { |s| s.section_plays.exists? }.map(&:os_type)
    if section_os.include?(host.os_type)
      true
    else
      render json: { error: "Хост «#{host.name}» (ОС #{host.os_type}) не подходит по ОС ни одному непустому ветвлению плейбука" }, status: :unprocessable_entity
      false
    end
  end

  # Блокирует запрос до терминального статуса (или лимита WAIT_LIMIT). Статус
  # выводится из состояния на диске (Run#refresh_status!) — переживает рестарты Puma.
  def wait_for_completion(run)
    deadline = Time.current + WAIT_LIMIT
    loop do
      run.refresh_status!
      break if Run::TERMINAL_STATUSES.include?(run.status) || Time.current >= deadline

      sleep POLL_INTERVAL
    end
  end

  # Общий формат ответа запуска. output — полный текст лога (UTF-8, без base64).
  def run_payload(run)
    {
      run_id: run.id,
      status: run.status,
      exit_code: run.exit_code,
      output: File.exist?(run.log_path) ? File.read(run.log_path) : ""
    }
  end
end

