# Переменные плея/плейбука через JSON API.
#
# GET /api/variables?name=<имя>&type=play|playbook — список переменных со
# значениями: у плея — верхние блоки vars: (PlayVariableParser, тот же парсер,
# что питает форму запуска), у плейбука — объединение переменных всех плеев в
# порядке выполнения (PlaybookAssembler.variables_for). Разрешение цели по имени
# и коды ошибок — те же, что у POST /api/runs (см. Api::BaseController#resolve_target).
class Api::VariablesController < Api::BaseController
  # GET /api/variables?name=<имя>&type=play|playbook
  def show
    name = params[:name].to_s.strip
    render json: { error: "Укажите название плея или плейбука (name)" }, status: :unprocessable_entity and return if name.empty?

    return unless resolve_target(name)

    variables, error = parse_variables
    render json: { error: error }, status: :unprocessable_entity and return if error

    type = @playbook ? "playbook" : "play"
    render json: {
      name: name,
      type: type,
      variables: variables.map { |n, v| { name: n, value: mask_value(n, v) } }
    }
  end

  private

  # [[имя, значение], error]. Плей — верхние блоки vars:; плейбук — объединение
  # переменных всех плеев (при дубликате побеждает первое вхождение).
  def parse_variables
    if @playbook
      begin
        [PlaybookAssembler.variables_for(@playbook), nil]
      rescue PlaybookAssembler::AssemblyError => e
        [nil, e.message]
      end
    else
      result = PlayVariableParser.parse(@play.content)
      result.ok? ? [result.variables, nil] : [nil, result.error]
    end
  end

  # Значения переменных с «секретными» именами наружу не отдаём — как в UI
  # (runs/show.html.erb маскирует их через secret_like?).
  def mask_value(name, value)
    name.to_s =~ /passw|secret|token/i ? "***" : value
  end
end
