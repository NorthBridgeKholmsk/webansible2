# Сборка ansible-playbook YAML из плейбука (ветвления по ОС + плеи).
#
# Результат — один файл с несколькими plays: каждый верхний блок каждого
# плея получает «hosts: <os_type ветвления>», чтобы Ansible запускал его на
# хостах соответствующей группы инвентаря (см. RunLauncher.build_inventory).
# Порядок блоков: порядок ветвлений, внутри — порядок плеев (position).
class PlaybookAssembler
  class AssemblyError < StandardError; end

  # Возвращает YAML-строку готового к запуску плейбука.
  # include_section_play_ids: nil — все плеи; массив id PlaybookSectionPlay —
  # только они (исключение отдельных плеев из конкретного запуска).
  def self.assemble(playbook, include_section_play_ids: nil)
    entries = []
    included_section_plays(playbook, include_section_play_ids).each do |section, sp|
      parse_blocks(sp.play).each do |block|
        block["hosts"] = section.os_type
        entries << block
      end
    end

    if entries.empty?
      raise AssemblyError, assembly_empty_message(playbook, include_section_play_ids)
    end

    # to_yaml сам добавляет маркер документа «---» — не дублируем его в шапке,
    # иначе первый документ оказывается пустым и safe_load отдаёт nil.
    header = "# Плейбук: #{playbook.name}\n# Собрано из #{entries.size} блоков (ветвления по ОС)\n"
    header + entries.to_yaml
  end

  # Переменные всех плеев плейбука в порядке выполнения (блоки vars:),
  # при дубликате имени побеждает первое вхождение — как внутри одного файла.
  # Плей без vars: (или с пустым содержимым) просто не даёт переменных;
  # битый YAML — AssemblyError (как в assemble).
  def self.variables_for(playbook, include_section_play_ids: nil)
    variables = []
    seen = {}
    included_section_plays(playbook, include_section_play_ids).each do |_section, sp|
      parse_blocks(sp.play).each do |block|
        vars = block["vars"]
        next unless vars.is_a?(Hash)

        vars.each do |name, value|
          name_s = name.to_s.strip
          next if name_s.empty? || seen[name_s]

          seen[name_s] = true
          variables << [name_s, PlayVariableParser.coerce_value(value)]
        end
      end
    end
    variables
  end

  # Включённые section_plays в порядке выполнения: секции по id, внутри — по
  # position. include_section_play_ids: nil → все; массив id → только эти
  # (остальные плеи ветвления пропускаются). Возвращает пары [секция, sp].
  def self.included_section_plays(playbook, include_section_play_ids)
    allowed = include_section_play_ids ? Array(include_section_play_ids).map { |v| v.to_i } : nil
    result = []
    playbook.sections.each do |section|
      section.section_plays.order(:position).each do |sp|
        next if allowed && !allowed.include?(sp.id)

        result << [section, sp]
      end
    end
    result
  end

  # Сообщение об ошибке «пустой плейбук»: различаем «плеи не заданы» и
  # «все выбранные плеи исключены/пусты».
  def self.assembly_empty_message(playbook, include_section_play_ids)
    if include_section_play_ids.nil?
      "В плейбуке «#{playbook.name}» нет плеев — добавьте плеи в ветвления"
    else
      "В плейбуке «#{playbook.name}» не осталось ни одного включённого плея — снимите часть исключений"
    end
  end

  # Верхние блоки (plays) из YAML-содержимого плея. Битый YAML — AssemblyError
  # с именем плея; пустое содержимое — пустой массив (assemble отклонит плейбук).
  def self.parse_blocks(play)
    text = play.content.to_s.strip
    return [] if text.empty?

    documents =
      begin
        PlayVariableParser.split_documents(text).map do |chunk|
          next if chunk.nil? || chunk.strip.empty?

          Psych.safe_load(chunk, permitted_classes: [Date, Time])
        end.compact
      rescue Psych::Exception => e
        raise AssemblyError, "Плей «#{play.name}»: ошибка разбора YAML: #{e.message.lines.first.to_s.strip}"
      end

    blocks = []
    documents.each do |doc|
      case doc
      when Array then blocks.concat(doc)
      when Hash  then blocks << doc # одиночный блок без обёртки-списка
      end
    end
    blocks.select { |b| b.is_a?(Hash) }
  end
end
