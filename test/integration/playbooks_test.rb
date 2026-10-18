require "test_helper"

# Плейбуки — конструктор из плеев с ветвлением по ОС:
# создание через форму (вложенные атрибуты в два уровня), список с бейджами ОС,
# порядок плеев внутри ветвления, удаление ветвлений и очистка ссылок при удалении плея.
class PlaybooksTest < ActionDispatch::IntegrationTest
  setup do
    User.find_or_create_by!(login: "admin") do |user|
      user.password = "admin"
      user.password_confirmation = "admin"
      user.role = "admin"
      user.active = true
    end
    post sessions_path, params: { login: "admin", password: "admin" }
    assert_response :redirect

    @p1 = Play.create!(name: "pl-pb-1-#{SecureRandom.hex(2)}", os_type: "ubuntu")
    @p2 = Play.create!(name: "pl-pb-2-#{SecureRandom.hex(2)}", os_type: "ubuntu")
    @p3 = Play.create!(name: "pl-pb-3-#{SecureRandom.hex(2)}", os_type: "windows")
  end

  test "плейбук создаётся с двумя ветвлениями по ОС и порядком плеев" do
    post playbooks_path, params: { playbook: { name: "pb-ctor-#{SecureRandom.hex(3)}", description: "тест", sections_attributes: [
      { os_type: "ubuntu", section_plays_attributes: [{ play_id: @p2.id, position: 0 }, { play_id: @p1.id, position: 1 }] },
      { os_type: "windows", section_plays_attributes: [{ play_id: @p3.id, position: 0 }] }
    ] } }
    assert_response :redirect

    pb = Playbook.last
    assert_equal 2, pb.sections.count
    ubuntu = pb.sections.find_by(os_type: "ubuntu")
    windows = pb.sections.find_by(os_type: "windows")
    assert_not_nil ubuntu
    assert_not_nil windows
    # Порядок плеев внутри ветвления — по position (как в форме).
    assert_equal [@p2.id, @p1.id], ubuntu.section_plays.map(&:play_id)
    assert_equal [@p3.id], windows.section_plays.map(&:play_id)
  end

  test "плейбук без имени не создаётся" do
    post playbooks_path, params: { playbook: { name: "", sections_attributes: [] } }
    assert_response :unprocessable_entity
  end

  test "список показывает имя и все ОС ветвлений" do
    pb = Playbook.create!(name: "pb-list-#{SecureRandom.hex(3)}")
    s1 = pb.sections.create!(os_type: "ubuntu")
    s1.section_plays.create!(play: @p1, position: 0)
    pb.sections.create!(os_type: "windows") # пустое ветвление тоже отображается

    get playbooks_path
    assert_response :success
    body = @response.body
    assert_match(pb.name, body)
    assert_match(/<span class="badge bg-secondary[^"]*">ubuntu<\/span>/, body)
    assert_match(/<span class="badge bg-secondary[^"]*">windows<\/span>/, body)
  end

  test "show отображает ветвления с упорядоченными плеями" do
    pb = Playbook.create!(name: "pb-show-#{SecureRandom.hex(3)}")
    s = pb.sections.create!(os_type: "ubuntu")
    s.section_plays.create!(play: @p2, position: 0)
    s.section_plays.create!(play: @p1, position: 1)

    get playbook_path(pb)
    assert_response :success
    body = @response.body
    # Плей с position 0 идёт раньше.
    assert_includes body, @p2.name
    assert_includes body, @p1.name
    assert_operator body.index(@p2.name), :<, body.index(@p1.name)
  end

  test "редактирование: _destroy убирает ветвление и плей из него" do
    pb = Playbook.create!(name: "pb-edit-#{SecureRandom.hex(3)}")
    s1 = pb.sections.create!(os_type: "ubuntu")
    sp = s1.section_plays.create!(play: @p1, position: 0)
    s2 = pb.sections.create!(os_type: "windows")

    patch playbook_path(pb), params: { playbook: { name: pb.name, sections_attributes: [
      { id: s1.id, os_type: "ubuntu", section_plays_attributes: [{ id: sp.id, play_id: @p1.id, position: 0, _destroy: "1" }] },
      { id: s2.id, os_type: "windows", _destroy: "1" }
    ] } }
    assert_response :redirect

    pb.reload
    assert_equal 1, pb.sections.count
    assert_equal "ubuntu", pb.sections.first.os_type
    assert_empty pb.sections.first.section_plays
  end

  test "удаление плея убирает его из всех плейбуков" do
    pb = Playbook.create!(name: "pb-del-#{SecureRandom.hex(3)}")
    s = pb.sections.create!(os_type: "ubuntu")
    s.section_plays.create!(play: @p1, position: 0)

    @p1.destroy
    assert_empty PlaybookSectionPlay.all
  end

  test "пустая новая строка плея (без play_id) игнорируется при создании" do
    post playbooks_path, params: { playbook: { name: "pb-empty-row-#{SecureRandom.hex(3)}", sections_attributes: [
      { os_type: "ubuntu", section_plays_attributes: [{ play_id: @p1.id, position: 0 }, { play_id: "", position: 1 }] }
    ] } }
    assert_response :redirect

    sps = Playbook.last.sections.first.section_plays
    assert_equal 1, sps.count
    assert_equal @p1.id, sps.first.play_id
  end

  test "смена порядка плеев перетаскиванием сохраняется через position" do
    pb = Playbook.create!(name: "pb-order-#{SecureRandom.hex(3)}")
    s = pb.sections.create!(os_type: "ubuntu")
    sp1 = s.section_plays.create!(play: @p1, position: 0)
    sp2 = s.section_plays.create!(play: @p2, position: 1)

    # Форма после перетягивания строк: те же id, поменянные значения position.
    patch playbook_path(pb), params: { playbook: { name: pb.name, sections_attributes: [
      { id: s.id, os_type: "ubuntu", section_plays_attributes: [
        { id: sp2.id, play_id: @p2.id, position: 0 },
        { id: sp1.id, play_id: @p1.id, position: 1 }
      ] }
    ] } }
    assert_response :redirect

    s.reload
    assert_equal [@p2.id, @p1.id], s.section_plays.map(&:play_id)
  end

  test "форма конструктора содержит модалку выбора ОС и список плеев по ОС" do
    get new_playbook_path
    assert_response :success
    body = @response.body
    assert_includes body, 'id="playbook-os-modal"'
    assert_includes body, 'data-plays-by-os='
    assert_includes body, "pl-pb-1-" # имя плея внутри JSON-атрибута data-plays-by-os
  end

  test "смена ОС ветвления сбрасывает его плеи" do
    pb = Playbook.create!(name: "pb-os-reset-#{SecureRandom.hex(3)}")
    s = pb.sections.create!(os_type: "ubuntu")
    sp1 = s.section_plays.create!(play: @p1, position: 0)
    sp2 = s.section_plays.create!(play: @p2, position: 1)

    # Именно такой payload шлёт JS после подтверждения другой ОС в модалке.
    patch playbook_path(pb), params: { playbook: { name: pb.name, sections_attributes: [
      { id: s.id, os_type: "windows", section_plays_attributes: [
        { id: sp1.id, play_id: @p1.id, _destroy: "1" },
        { id: sp2.id, play_id: @p2.id, _destroy: "1" }
      ] }
    ] } }
    assert_response :redirect

    s.reload
    assert_equal "windows", s.os_type
    assert_empty s.section_plays
  end

  test "два ветвления с одной ОС создать нельзя" do
    name = "pb-dup-os-#{SecureRandom.hex(3)}"
    post playbooks_path, params: { playbook: { name: name, sections_attributes: [
      { os_type: "ubuntu" },
      { os_type: "ubuntu" }
    ] } }
    assert_response :unprocessable_entity # форма перерисована с ошибками

    assert_empty Playbook.where(name: name)
  end

  test "освободившуюся ОС удалённого ветвления можно занять другим" do
    pb = Playbook.create!(name: "pb-reuse-os-#{SecureRandom.hex(3)}")
    a = pb.sections.create!(os_type: "ubuntu")
    b = pb.sections.create!(os_type: "windows")

    patch playbook_path(pb), params: { playbook: { name: pb.name, sections_attributes: [
      { id: a.id, os_type: "ubuntu", _destroy: "1" },
      { id: b.id, os_type: "ubuntu" }
    ] } }
    assert_response :redirect

    assert_nil PlaybookSection.find_by(id: a.id)
    assert_equal "ubuntu", pb.sections.reload.first.os_type
  end

  test "форма редактирования содержит корректные имена полей _destroy" do
    pb = Playbook.create!(name: "pb-fields-#{SecureRandom.hex(3)}")
    s = pb.sections.create!(os_type: "ubuntu")
    sp = s.section_plays.create!(play: @p1, position: 0)

    get edit_playbook_path(pb)
    assert_response :success
    body = @response.body
    # Имена полей должны быть [...][_destroy] — с квадратными скобками. С круглыми
    # браузер шлёт ключ "(_destroy)", который Rails не распознаёт как флаг удаления,
    # и сохранённые плеи/ветвления молча переживали «удаление» в форме.
    assert_includes body, "section_plays_attributes][#{sp.id}][_destroy]"
    assert_includes body, "sections_attributes][#{s.id}][_destroy]"
  end

  test "show и index показывают метки ОС вместо сырых значений" do
    ZabbixOption.create!(category: "os_type", label: "RouteOS", value: "winbox", enabled: true)
    pb = Playbook.create!(name: "pb-labels-#{SecureRandom.hex(3)}")
    s = pb.sections.create!(os_type: "winbox")
    s.section_plays.create!(play: @p1, position: 0)

    get playbook_path(pb)
    assert_response :success
    # Бейдж должен показывать «RouteOS», а не сырое значение группы Zabbix.
    assert_includes @response.body, 'badge bg-primary">RouteOS</span>'
    assert_not_includes @response.body, "winbox"

    get playbooks_path
    assert_response :success
    assert_includes @response.body, 'badge bg-secondary me-1">RouteOS</span>'
  end

  test "в списке плейбуков видны все ОС ветвлений, даже без плеев" do
    ZabbixOption.create!(category: "os_type", label: "Linux", value: "linux_hosts", enabled: true)
    ZabbixOption.create!(category: "os_type", label: "RouteOS", value: "winbox", enabled: true)
    pb = Playbook.create!(name: "pb-all-os-#{SecureRandom.hex(3)}")
    s1 = pb.sections.create!(os_type: "linux_hosts")
    s1.section_plays.create!(play: @p1, position: 0)
    pb.sections.create!(os_type: "winbox") # ветвление без плеев

    get playbooks_path
    assert_response :success
    assert_includes @response.body, 'badge bg-secondary me-1">Linux</span>'
    assert_includes @response.body, 'badge bg-secondary me-1">RouteOS</span>'
  end
end