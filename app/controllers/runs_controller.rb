class RunsController < ApplicationController
  # GET /runs — история запусков: список с датой/временем, пользователем и
  # статусом; клик по строке — страница запуска (/runs/:id) с выводом.
  def index
    # Статус выводится из состояния на диске (Run#refresh_status!): обновляем все
    # незавершённые запуски ДО фильтрации, чтобы фильтр и список были актуальны.
    # Терминальные статусы «липкие» — они не пересчитываются.
    Run.where(status: [Run::STATUS_PENDING, Run::STATUS_RUNNING]).find_each(&:refresh_status!)

    scope = Run.includes(:user, :play, :playbook).order(created_at: :desc, id: :desc)
    if params[:status].present? && Run::STATUSES.include?(params[:status])
      scope = scope.where(status: params[:status])
    end
    @runs = paginate(scope)
    content_for(:page_title) { "История запусков" }
  end

  # GET /run — страница запуска плея или плейбука.
  def new
    @plays = Play.includes(:project_group).order(:name)
    @playbooks = Playbook.includes(:project_group).order(:name)
    # Группы для селекторов страницы запуска — не выбираемые заголовки <optgroup>.
    @play_groups = ProjectGroup.play.order(:name)
    @playbook_groups = ProjectGroup.playbook.order(:name)
    @all_hosts = Host.includes(:organization).order(:name)

    # Глубокие ссылки ?play_id=N / ?playbook_id=N: предзаполняем переменные,
    # чтобы страница выглядела так же, как после выбора через JS.
    if params[:play_id].present?
      @play = Play.find_by(id: params[:play_id])
      result = PlayVariableParser.parse(@play&.content)
      @parsed_variables = result.ok? ? result.variables : []
      @variables_error = result.error unless result.ok?
    elsif params[:playbook_id].present?
      @playbook = Playbook.find_by(id: params[:playbook_id])
      if @playbook
        begin
          @parsed_variables = PlaybookAssembler.variables_for(@playbook)
        rescue PlaybookAssembler::AssemblyError => e
          @variables_error = e.message
        end
        @parsed_variables ||= []
        # Чеклист плеев для server-side рендера (глубокая ссылка): все включены.
        @playbook_plays = playbook_sections_with_plays(@playbook)
      end
    end

    content_for(:page_title) { "Запуск" }
  end

  # GET /run/variables?play_id=N — JSON-список переменных плея (блоки vars:
  # в начале файла). Вызывается fetch'ем из JS при смене выбранного плея,
  # без перезагрузки страницы.
  # GET /run/variables?playbook_id=N — то же для плейбука: объединение
  # переменных всех плеев + сводка ветвлений (для отображения в форме).
  def variables
    if params[:play_id].present?
      play = Play.find_by(id: params[:play_id])
      if play.nil?
        render json: { error: "Плей не найден" }, status: :not_found and return
      end

      result = PlayVariableParser.parse(play.content)
      if result.ok?
        render json: result.variables.map { |name, value| { name: name, value: value } }
      else
        render json: { error: result.error }, status: :unprocessable_entity
      end
    elsif params[:playbook_id].present?
      playbook = Playbook.find_by(id: params[:playbook_id])
      if playbook.nil?
        render json: { error: "Плейбук не найден" }, status: :not_found and return
      end

      # Переменные пересчитываем только по включённым плеям (если клиент прислал
      # выбор), чтобы -e не переопределял значения исключённых плеев.
      included = params[:included_section_play_ids]
      begin
        parsed = PlaybookAssembler.variables_for(playbook, include_section_play_ids: included)
      rescue PlaybookAssembler::AssemblyError => e
        render json: { error: e.message }, status: :unprocessable_entity and return
      end

      render json: {
        variables: parsed.map { |name, value| { name: name, value: value } },
        sections: playbook_sections_with_plays(playbook)
      }
    else
      render json: { error: "Укажите плей или плейбук" }, status: :unprocessable_entity
    end
  end

  # POST /run — запуск плея или плейбука на выбранных хостах: создаёт Run со
  # снапшотом, пишет файлы (YAML/инвентарь/переменные) и стартует
  # ansible-playbook отсоединённым процессом. Страница запуска — /runs/:id.
  def create
    @plays = Play.includes(:project_group).order(:name)
    @playbooks = Playbook.includes(:project_group).order(:name)
    # Для перерисовки формы при ошибке (422): те же селекторы с группами.
    @play_groups = ProjectGroup.play.order(:name)
    @playbook_groups = ProjectGroup.playbook.order(:name)
    @all_hosts = Host.includes(:organization).order(:name)
    @errors = nil

    # Чекбоксы списка хостов шлют массив host_ids[]; для совместимости
    # принимаем и старую запятой-строку.
    raw_host_ids = params[:host_ids]
    host_ids = (raw_host_ids.is_a?(Array) ? raw_host_ids : raw_host_ids.to_s.split(","))
             .map(&:to_s).reject { |v| v.strip.empty? }

    # Целевой объект — либо плейбук, либо плей (селекторы взаимоисключающие).
    @playbook = Playbook.find_by(id: params[:playbook_id]) if params[:playbook_id].present?
    @play = Play.find_by(id: params[:play_id]) if @playbook.nil? && params[:play_id].present?
    hosts = Host.where(id: host_ids).includes(:organization).to_a

    # При ошибке ниже (422) форма перерисовывается — восстанавливаем в ней выбор хостов.
    @preselected_host_ids = host_ids

    render_new_error("Выберите плей или плейбук и хотя бы один хост.", 1) and return if @playbook.nil? && @play.nil?
    render_new_error("Выберите хотя бы один хост.", 3) and return if hosts.empty?

    # Плейбук: какие плеи включить в этот запуск. Чекбокс-группа шлёт массив
    # included_section_play_ids[]; скрытое sentinel-поле (пустая строка) отличает
    # «сняты все галки» от «чеклиста не было вовсе». nil → все плеи (совместимость).
    include_sp_ids = nil
    excluded_snapshot = []
    if @playbook
      all_sps = @playbook.sections.includes(section_plays: :play).flat_map do |section|
        section.section_plays.sort_by(&:position).map { |sp| [section, sp] }
      end

      valid_sp_ids = all_sps.map { |_s, sp| sp.id }
      raw_included = params[:included_section_play_ids]
      if raw_included.is_a?(Array) # чеклист был отправлен (хотя бы sentinel-поле)
        include_sp_ids = raw_included.map(&:to_i).reject(&:zero?).select { |i| valid_sp_ids.include?(i) }
        render_new_error("Выберите хотя бы один плей для запуска.", 1) and return if include_sp_ids.empty?

        excluded_snapshot = all_sps.reject { |_s, sp| include_sp_ids.include?(sp.id) }
                                  .map { |section, sp| { "os" => section.os_type, "play" => sp.play&.name.to_s } }
      end
    end

    # Содержимое запуска: YAML плея как есть либо собранный multi-OS плейбук.
    content =
      if @playbook
        begin
          PlaybookAssembler.assemble(@playbook, include_section_play_ids: include_sp_ids)
        rescue PlaybookAssembler::AssemblyError => e
          render_new_error(e.message, 1) and return
        end
      else
        @play.content
      end

    # Плейбук: хотя бы один выбранный хост должен совпадать по ОС с непустым
    # ветвлением (иначе все plays останутся без хостов). Учитываем только
    # включённые плеи — ветвь может стать пустой после исключения.
    if @playbook
      section_os = if include_sp_ids
                     all_sps.select { |_s, sp| include_sp_ids.include?(sp.id) }.map { |section, _sp| section.os_type }
                   else
                     @playbook.sections.select { |s| s.section_plays.exists? }.map(&:os_type)
                   end
      unless hosts.any? { |h| section_os.include?(h.os_type) }
        render_new_error("Ни один выбранный хост не подходит по ОС ни одному непустому ветвлению плейбука.", 3) and return
      end
    end

    form_vars = RunVariables.from_form(params)
    host_entries = hosts.map { |h| [h.name, RunVariables.for_host(h), h.os_type] }

    run_attrs = {
      user: current_user,
      status: Run::STATUS_PENDING,
      hosts_snapshot: hosts.map { |h| { "name" => h.name, "ip" => h.ip } },
      variables: { "form" => form_vars, "hosts" => host_entries.map { |n, v, _| [n, v] }.to_h }
    }
    if @playbook
      run_attrs[:playbook] = @playbook
      run_attrs[:excluded_plays] = excluded_snapshot
    else
      run_attrs[:play] = @play
    end

    run = Run.create!(run_attrs)

    begin
      RunLauncher.launch(run, content: content, hosts: host_entries, form_vars: form_vars)
    rescue StandardError => e
      # Процесс не стартовал — помечаем запуск провалившимся и показываем ошибку.
      run.update_columns(status: Run::STATUS_FAILED, finished_at: Time.current)
      Rails.logger.error("Run ##{run.id} launch failed: #{e.message}")
      render_new_error("Не удалось запустить ansible-playbook: #{e.message}", 3) and return
    end

    redirect_to run_show_path(run)
  end

  # GET /runs/:id — страница запуска с live-выводом (JS опрашивает output).
  def show
    @run = Run.find(params[:id])
    @run.refresh_status!
    content_for(:page_title) { "Запуск ##{@run.id}" }
  end

  # GET /runs/:id/output?after=N — новый кусок вывода начиная с байта N.
  # Чанк кодируется base64, чтобы мультибайтный UTF-8 не ломался на границе.
  def output
    run = Run.find(params[:id])
    run.refresh_status!
    chunk, size = run.read_output(params.fetch(:after, 0).to_i)
    render json: {
      status: run.status,
      exit_code: run.exit_code,
      size: size,
      chunk_b64: Base64.strict_encode64(chunk)
    }
  end

  # POST /runs/:id/cancel — прерывание идущего запуска (кнопка «Прервать»).
  # Run#stop! шлёт SIGTERM группе процессов ansible-playbook и помечает run как
  # cancelled; если группа не умерла, refresh_status! догонит её KILL'ом.
  def cancel
    @run = Run.find(params[:id])
    if @run.stop!
      Rails.logger.info("Run ##{@run.id} cancelled by #{current_user&.login}")
      redirect_to run_show_path(@run), notice: "Запуск прерван"
    else
      # Уже завершён (в т.ч. повторный клик по кнопке до редиректа).
      redirect_to run_show_path(@run), alert: "Запуск уже завершён"
    end
  end

  helper do
    RUN_STATUS_LABELS = {
      Run::STATUS_PENDING => "Ожидает",
      Run::STATUS_RUNNING => "Выполняется",
      Run::STATUS_SUCCEEDED => "Завершён успешно",
      Run::STATUS_FAILED => "Ошибка",
      Run::STATUS_CANCELLED => "Прерван"
    }.freeze

    def run_status_label(status)
      RUN_STATUS_LABELS.fetch(status, status.to_s)
    end

    def run_status_badge_class(status)
      case status
      when Run::STATUS_SUCCEEDED then "bg-success"
      when Run::STATUS_FAILED    then "bg-danger"
      when Run::STATUS_RUNNING   then "bg-primary"
      when Run::STATUS_CANCELLED then "bg-warning text-dark"
      else "bg-secondary"
      end
    end

    def format_run_time(time)
      time ? time.strftime("%d.%m.%Y %H:%M:%S") : "—"
    end

    # Опции фильтра по статусу на странице истории запусков.
    def run_status_filter_options
      [["Все", ""]] + Run::STATUSES.map { |s| [run_status_label(s), s] }
    end

    # Значения с «секретными» именами не показываем в UI.
    def secret_like?(name)
      !!(name.to_s =~ /passw|secret|token/i)
    end
  end

  private

  # Секции плейбука с плеями для чеклиста выбора (форма + /run/variables):
  # [{os:, label:, count:, items:}]; items — [{id, name, position}] по порядку.
  def playbook_sections_with_plays(playbook)
    sections = playbook.sections.includes(section_plays: :play).to_a
    sections.map do |section|
      sps = section.section_plays.sort_by(&:position)
      {
        os: section.os_type,
        label: os_label(section.os_type),
        count: sps.size,
        items: sps.map { |sp| { id: sp.id, name: sp.play&.name.to_s, position: sp.position } }
      }
    end
  end

  # Ошибка формы запуска: сохраняем предзаполнение переменных выбранного
  # объекта, чтобы повторный рендер не терял состояние. error_step — шаг
  # мастера (1/2/3), на котором форма должна открыться при перерисовке.
  def render_new_error(message, error_step = 1)
    @errors = message
    @error_step = error_step
    if @playbook && !@parsed_variables
      begin
        @parsed_variables = PlaybookAssembler.variables_for(@playbook)
      rescue PlaybookAssembler::AssemblyError
        # Ошибка сборки уже в сообщении — переменные не показываем.
      end
    elsif @play && !@parsed_variables
      result = PlayVariableParser.parse(@play.content)
      @parsed_variables = result.ok? ? result.variables : []
    end
    render :new, status: :unprocessable_entity
  end

  # Подпись os_type из справочника Zabbix (как host_option_label в вьюхах).
  def os_label(os_type)
    ZabbixOption.options_for("os_type").to_h.invert[os_type.to_s] || os_type.to_s
  end
end