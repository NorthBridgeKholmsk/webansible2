module ApplicationHelper
  def yes_icon
    content_tag(:i, "", class: "bi bi-check-circle-fill text-success")
  end

  def no_icon
    content_tag(:i, "", class: "bi bi-x-circle text-muted")
  end

  def role_badge_class(role)
    case role.to_s
    when "admin" then "bg-danger"
    when "editor" then "bg-warning text-dark"
    else "bg-secondary"
    end
  end

  def page_title_text
    content_for(:page_title) || "WebAnsible"
  end

  # Актуальная тема (light/dark) из глобальных настроек (БД).
  # Используется layout, чтобы применять сохранённую тему без JS.
  def settings_theme
    Settings::AppConfig.new["theme"] || "light"
  end

  # Варианты для select в форме хоста: текст опции = отображаемое имя,
  # значение = группа Zabbix (для ролей — перечень имён хостов Zabbix).
  # Список подтягивается из настроек (здесь и там же).
  def host_option_select_options(category)
    ZabbixOption.options_for(category)
  end

  # Отображаемое имя типа ОС (label из «Типов ОС») по значению;
  # если значения нет среди включённых опций — показываем само значение.
  def host_option_label(category, value)
    return "" if value.blank?
    ZabbixOption.options_for(category).to_h.invert[value] || value
  end

  # Значение переменной запуска — структура (список/хэш из vars: плея)? Такие
  # значения в форме показываем read-only с предпросмотром, а саму структуру несём
  # в скрытом поле raw_value как JSON (декодирует RunVariables.from_form).
  def variable_structured?(value)
    value.is_a?(Array) || value.is_a?(Hash)
  end

  # Опции селекторов «Плей»/«Плейбук» на странице запуска с не выбираемыми группами:
  # группы образуют дерево <optgroup> (подгруппы вложены в родительскую), безгрупповые —
  # в секцию «Без группы». Заголовки optgroup выбрать нельзя (только записи).
  def grouped_select_options(items, groups, selected_id)
    by_group = items.group_by(&:project_group_id)
    html = ActiveSupport::SafeBuffer.new
    render_level = lambda do |parent_id|
      level = ActiveSupport::SafeBuffer.new
      groups.to_a.select { |g| g.parent_id == parent_id }.sort_by(&:name).each do |g|
        sub_items = by_group[g.id] || []
        nested = render_level.call(g.id)
        next if sub_items.empty? && nested.empty?

        inner = ActiveSupport::SafeBuffer.new
        inner << options_for_select(sub_items.map { |i| [i.name, i.id] }, selected_id)
        inner << nested
        level << content_tag(:optgroup, inner, label: g.name)
      end
      level
    end
    html << render_level.call(nil)
    if (rest = by_group[nil]).present?
      html << content_tag(:optgroup, options_for_select(rest.map { |i| [i.name, i.id] }, selected_id), label: "Без группы")
    end
    html
  end

  # Человекочитаемый предпросмотр структуры для поля формы: список скаляров —
  # "a, b", сложное (вложенные списки/хэши) — компактный JSON.
  def variable_preview(value)
    return value.to_s unless variable_structured?(value)

    if value.is_a?(Array) && value.all? { |v| v.is_a?(String) || v.is_a?(Numeric) }
      value.join(", ")
    else
      JSON.generate(value)
    end
  end
end
