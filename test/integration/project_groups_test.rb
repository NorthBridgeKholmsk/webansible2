require "test_helper"

# Группы проекта (папки) для плеев/плейбуков:
# - инлайн-создание/переименование/удаление со страниц списков;
# - единое дерево списка: корневые группы по алфавиту; в теле группы сначала
#   подгруппы (по алфавиту), затем прямые записи, с отступами по глубине;
#   счётчик группы — общее число записей со всеми подгруппами;
#   нераспределённые записи — строки верхнего уровня после всех групп;
# - отдельные пространства имён по kind: одинаковое имя в плеях и плейбуках
#   допустимо, внутри одного списка — нет (регистр не важен);
# - удаление группы записи не удаляет — они становятся нераспределёнными, а её
#   подгруппы поднимаются на верхний уровень;
# - drag&drop: PATCH move_group переносит запись в группу/подгруппу или без группы;
# - страница запуска: группы — не выбираемые заголовки <optgroup>.
class ProjectGroupsTest < ActionDispatch::IntegrationTest
  setup do
    User.find_or_create_by!(login: "admin") do |user|
      user.password = "admin"
      user.password_confirmation = "admin"
      user.role = "admin"
      user.active = true
    end
    post sessions_path, params: { login: "admin", password: "admin" }
    assert_response :redirect

    @suffix = SecureRandom.hex(3)
  end

  def create_group(kind, name)
    post project_groups_path, params: { project_group: { kind: kind, name: name } }
  end

  test "группа создаётся со страницы списка и показывается секцией" do
    create_group("play", "grp-#{@suffix}")
    assert_response :redirect
    assert_redirected_to plays_path
    assert ProjectGroup.play.exists?(name: "grp-#{@suffix}")

    get plays_path
    assert_response :success
    assert_match(%(>grp-#{@suffix}</span>), @response.body)
    # Узел группы несёт триггер сворачивания (data-ba-collapse → тело узла).
    assert_match(/class="ba-group-label" data-ba-collapse="#pg-body-\d+"/, @response.body)
  end

  test "группа создаётся со страницы списка файлов и редиректит на файлы" do
    create_group("file", "fgrp-#{@suffix}")
    assert_response :redirect
    # Регрессия: раньше kind "file" падал в ветку плейбуков и открывал /playbooks.
    assert_redirected_to files_path
    assert ProjectGroup.file.exists?(name: "fgrp-#{@suffix}")

    get files_path
    assert_response :success
    assert_match(%(>fgrp-#{@suffix}</span>), @response.body)
  end

  test "в дереве нет дублирующихся id инлайн-форм групп" do
    root = ProjectGroup.create!(name: "idroot-#{@suffix}", kind: "play")
    ProjectGroup.create!(name: "idsub-#{@suffix}", kind: "play", parent_id: root.id)

    get plays_path
    assert_response :success
    ids = Nokogiri::HTML(@response.body).css("[id]").map { |el| el["id"] }
    form_ids = ids.select { |id| id.start_with?("pg-", "project_group") }
    dups = form_ids.tally.select { |_id, count| count > 1 }.keys
    # project_group_name и подобные авто-id форм должны быть уникальны на странице.
    assert_empty dups, "дублирующиеся id: #{dups.join(', ')}"
  end

  test "одинаковое имя допустимо в разных kind, но не внутри одного" do
    create_group("play", "dup-#{@suffix}")
    # То же имя для плейбуков — отдельное пространство имён.
    create_group("playbook", "dup-#{@suffix}")
    assert_response :redirect
    assert_equal 2, ProjectGroup.where(name: "dup-#{@suffix}").count

    # Дубль внутри kind отклоняется (регистр не важен), флеш с ошибкой.
    assert_no_difference -> { ProjectGroup.count } do
      post project_groups_path, params: { project_group: { kind: "play", name: "DUP-#{@suffix}" } }
    end
    follow_redirect!
    assert_match(/Не удалось создать группу/, @response.body)
  end

  test "плей привязывается к группе через форму и показывается в её секции" do
    g = ProjectGroup.create!(name: "asg-#{@suffix}", kind: "play")
    Play.create!(name: "pl-other-#{@suffix}", os_type: "ubuntu", content: "---\n")

    post plays_path, params: { play: { name: "pl-in-#{@suffix}", os_type: "ubuntu", content: "---\n", project_group_id: g.id } }
    assert_response :redirect
    pl = Play.find_by(name: "pl-in-#{@suffix}")
    refute_nil pl
    assert_equal g.id, pl.project_group_id

    get plays_path
    assert_response :success
    # Плей идёт после шапки своей группы; безгрупповой — строка верхнего уровня.
    g_pos = @response.body.index(%(>asg-#{@suffix}</span>))
    in_pos = @response.body.index("pl-in-#{@suffix}")
    assert g_pos && in_pos, "узел группы с плейм не найден"
    assert g_pos < in_pos, "плей должен идти после шапки своей группы"
    top_rows = Nokogiri::HTML(@response.body).at_css("#plays-tree").css("> .ba-record-row").map(&:text)
    assert_includes top_rows.join(" "), "pl-other-#{@suffix}", "безгрупповой плей должен быть строкой верхнего уровня"
  end

  test "переименование группы сохраняет привязку плеев" do
    g = ProjectGroup.create!(name: "old-#{@suffix}", kind: "play")
    Play.create!(name: "pl-rn-#{@suffix}", os_type: "ubuntu", content: "---\n", project_group_id: g.id)

    patch project_group_path(g), params: { project_group: { name: "new-#{@suffix}" } }
    assert_response :redirect
    assert_equal "new-#{@suffix}", g.reload.name

    get plays_path
    new_pos = @response.body.index(%(>new-#{@suffix}</span>))
    pl_pos = @response.body.index("pl-rn-#{@suffix}")
    assert new_pos && pl_pos, "переименованная группа с плейм не найдена"
    assert new_pos < pl_pos, "плей должен остаться в группе после переименования"
  end

  test "удаление группы переводит плеи в «Без группы», не удаляя их" do
    g = ProjectGroup.create!(name: "del-#{@suffix}", kind: "play")
    pl = Play.create!(name: "pl-del-#{@suffix}", os_type: "ubuntu", content: "---\n", project_group_id: g.id)

    delete project_group_path(g)
    assert_response :redirect
    assert_nil ProjectGroup.find_by(id: g.id)
    assert_equal 1, Play.where(name: "pl-del-#{@suffix}").count
    assert_nil pl.reload.project_group_id

    get plays_path
    top_rows = Nokogiri::HTML(@response.body).at_css("#plays-tree").css("> .ba-record-row").map(&:text)
    assert_includes top_rows.join(" "), "pl-del-#{@suffix}", "плей должен стать строкой верхнего уровня (без группы)"
  end

  test "группы плейбуков: создание, привязка через форму, секция в списке" do
    create_group("playbook", "pbgrp-#{@suffix}")
    g = ProjectGroup.find_by(name: "pbgrp-#{@suffix}", kind: "playbook")
    refute_nil g

    post playbooks_path, params: { playbook: { name: "pb-in-#{@suffix}", project_group_id: g.id } }
    assert_response :redirect
    pb = Playbook.find_by(name: "pb-in-#{@suffix}")
    refute_nil pb
    assert_equal g.id, pb.project_group_id

    get playbooks_path
    g_pos = @response.body.index(%(>pbgrp-#{@suffix}</span>))
    pb_pos = @response.body.index("pb-in-#{@suffix}")
    assert g_pos && pb_pos, "узел группы плейбуков не найден"
    assert g_pos < pb_pos, "плейбук должен идти после шапки своей группы"
  end

  test "страница запуска: группы — не выбираемые optgroup, выбранный плей сохраняется" do
    g1 = ProjectGroup.create!(name: "rg1-#{@suffix}", kind: "play")
    g2 = ProjectGroup.create!(name: "rg2-#{@suffix}", kind: "play")
    p1 = Play.create!(name: "pl-g1-#{@suffix}", os_type: "ubuntu", content: "---\n", project_group_id: g1.id)
    Play.create!(name: "pl-g2-#{@suffix}", os_type: "ubuntu", content: "---\n", project_group_id: g2.id)
    Play.create!(name: "pl-none-#{@suffix}", os_type: "ubuntu", content: "---\n")

    get new_run_path
    assert_response :success
    # Заголовки групп — optgroup (выбрать их нельзя), безгрупповые — «Без группы».
    assert_match(%(<optgroup label="rg1-#{@suffix}">), @response.body)
    assert_match(%(<optgroup label="rg2-#{@suffix}">), @response.body)
    assert_match(%(<optgroup label="Без группы">), @response.body)

    play_select = @response.body[/<select[^>]*id="run-play-select"[^>]*>.*?<\/select>/m]
    refute_nil play_select, "селект плея не найден"
    g1_block = play_select[/<optgroup label="rg1-#{Regexp.escape(@suffix)}">.*?<\/optgroup>/m]
    assert_match("pl-g1-#{@suffix}", g1_block)
    assert_no_match("pl-g2-#{@suffix}", g1_block, "плей другой группы не должен попасть в чужой optgroup")
    none_block = play_select[/<optgroup label="Без группы">.*?<\/optgroup>/m]
    assert_match("pl-none-#{@suffix}", none_block)

    # Глубокая ссылка: выбранный плей помечен selected внутри своей группы.
    get new_run_path, params: { play_id: p1.id }
    sel = @response.body[/<select[^>]*id="run-play-select"[^>]*>.*?<\/select>/m]
    assert_match(%(<option selected="selected" value="#{p1.id}">pl-g1-#{@suffix}</option>), sel)
  end

  test "подгруппа создаётся внутри родительской и рендерится в её секции" do
    root = ProjectGroup.create!(name: "nroot-#{@suffix}", kind: "play")
    post project_groups_path, params: { project_group: { kind: "play", name: "nsub-#{@suffix}", parent_id: root.id } }
    assert_response :redirect
    sub = ProjectGroup.find_by(name: "nsub-#{@suffix}")
    refute_nil sub
    assert_equal root.id, sub.parent_id

    Play.create!(name: "pl-nsub-#{@suffix}", os_type: "ubuntu", content: "---\n", project_group_id: sub.id)

    get plays_path
    assert_response :success
    # Форма создания подгруппы доступна в шапке родительской группы.
    assert_match("pg-newchild-#{root.id}", @response.body)
    root_pos = @response.body.index(%(>nroot-#{@suffix}</span>))
    sub_pos = @response.body.index(%(>nsub-#{@suffix}</span>))
    pl_pos = @response.body.index("pl-nsub-#{@suffix}")
    assert root_pos && sub_pos && pl_pos, "вложенный узел группы не найден"
    assert root_pos < sub_pos && sub_pos < pl_pos, "плей должен быть внутри подгруппы"
  end

  test "родитель другого kind игнорируется: группа становится корневой" do
    pb_group = ProjectGroup.create!(name: "pbpar-#{@suffix}", kind: "playbook")
    post project_groups_path, params: { project_group: { kind: "play", name: "orphan-#{@suffix}", parent_id: pb_group.id } }
    assert_response :redirect
    g = ProjectGroup.find_by(name: "orphan-#{@suffix}")
    refute_nil g
    assert_nil g.parent_id, "группа не должна привязаться к родителю другого списка"
  end

  test "удаление группы поднимает подгруппы на верхний уровень, плеи остаются в них" do
    root = ProjectGroup.create!(name: "droot-#{@suffix}", kind: "play")
    child = ProjectGroup.create!(name: "dchild-#{@suffix}", kind: "play", parent_id: root.id)
    pl = Play.create!(name: "pl-dchild-#{@suffix}", os_type: "ubuntu", content: "---\n", project_group_id: child.id)

    delete project_group_path(root)
    assert_response :redirect
    assert_nil ProjectGroup.find_by(id: root.id)
    assert_nil child.reload.parent_id, "подгруппа должна подняться на верхний уровень"
    # Плей живёт в подгруппе — он остаётся в ней (та стала корневой).
    assert_equal 1, Play.where(name: "pl-dchild-#{@suffix}").count
    assert_equal child.id, pl.reload.project_group_id

    get plays_path
    assert_response :success
    child_pos = @response.body.index(%(>dchild-#{@suffix}</span>))
    pl_pos = @response.body.index("pl-dchild-#{@suffix}")
    assert child_pos && pl_pos, "поднятая подгруппа и плей не найдены после удаления"
    assert child_pos < pl_pos, "плей должен остаться в поднятой подгруппе"
  end

  test "страница запуска: подгруппа — вложенный optgroup внутри родительской" do
    g1 = ProjectGroup.create!(name: "rg-#{@suffix}", kind: "play")
    sg = ProjectGroup.create!(name: "sub-#{@suffix}", kind: "play", parent_id: g1.id)
    Play.create!(name: "pl-sub-#{@suffix}", os_type: "ubuntu", content: "---\n", project_group_id: sg.id)
    Play.create!(name: "pl-root-#{@suffix}", os_type: "ubuntu", content: "---\n", project_group_id: g1.id)

    get new_run_path
    assert_response :success
    sel = @response.body[/<select[^>]*id="run-play-select"[^>]*>.*?<\/select>/m]
    refute_nil sel, "селект плея не найден"
    g1_start = sel.index(%(<optgroup label="rg-#{@suffix}">))
    sg_start = sel.index(%(<optgroup label="sub-#{@suffix}">))
    assert g1_start && sg_start, "вложенный optgroup не найден"
    assert g1_start < sg_start, "optgroup подгруппы должен быть внутри optgroup родителя"

    sg_block = sel[sg_start..][/<optgroup label="sub-#{Regexp.escape(@suffix)}">.*?<\/optgroup>/m]
    refute_nil sg_block
    assert_match("pl-sub-#{@suffix}", sg_block, "плей подгруппы должен быть внутри её optgroup")
    assert_no_match("pl-root-#{@suffix}", sg_block, "прямой плей родителя не должен попасть в optgroup подгруппы")
  end

  test "селект формы показывает иерархический лейбл «Родитель / Подгруппа»" do
    root = ProjectGroup.create!(name: "froot-#{@suffix}", kind: "play")
    ProjectGroup.create!(name: "fsub-#{@suffix}", kind: "play", parent_id: root.id)

    get new_play_path
    assert_response :success
    assert_match(%(>froot-#{@suffix} / fsub-#{@suffix}</option>), @response.body)
  end

  # ===== Drag&drop: PATCH move_group (перенос записи между группами) =====

  test "move_group переносит плей в группу, подгруппу и обратно без группы" do
    root = ProjectGroup.create!(name: "mv-#{@suffix}", kind: "play")
    sub = ProjectGroup.create!(name: "mvsub-#{@suffix}", kind: "play", parent_id: root.id)
    pl = Play.create!(name: "pl-mv-#{@suffix}", os_type: "ubuntu", content: "---\n")

    patch "/plays/#{pl.id}/move_group", params: { project_group_id: root.id }
    assert_response :success
    assert_equal root.id, pl.reload.project_group_id
    # Ответ — turbo-stream, заменяющий обёртку дерева (дерево + подсказка).
    assert_match(%(target="plays-tree-wrap"), @response.body)
    # В шаблоне замены ровно одна подсказка и обе обёртки: JS-замена по id
    # не должна оставлять дубли подсказки под деревом.
    assert_equal 1, @response.body.scan("Перетащите запись").size
    assert_match(%(id="plays-tree-wrap"), @response.body)

    patch "/plays/#{pl.id}/move_group", params: { project_group_id: sub.id }
    assert_response :success
    assert_equal sub.id, pl.reload.project_group_id

    # Пустое значение — возврат без группы.
    patch "/plays/#{pl.id}/move_group", params: { project_group_id: "" }
    assert_response :success
    assert_nil pl.reload.project_group_id
  end

  test "move_group отклоняет группу другого kind и несуществующую" do
    pb_group = ProjectGroup.create!(name: "mvpb-#{@suffix}", kind: "playbook")
    pl = Play.create!(name: "pl-mvk-#{@suffix}", os_type: "ubuntu", content: "---\n")

    patch "/plays/#{pl.id}/move_group", params: { project_group_id: pb_group.id }
    assert_response :unprocessable_entity
    assert_nil pl.reload.project_group_id, "плей не должен попасть в группу плейбуков"

    patch "/plays/#{pl.id}/move_group", params: { project_group_id: 9_999_999 }
    assert_response :unprocessable_entity
    assert_nil pl.reload.project_group_id
  end

  test "move_group переносит плейбук в группу плейбуков" do
    g = ProjectGroup.create!(name: "mvpg-#{@suffix}", kind: "playbook")
    pb = Playbook.create!(name: "pb-mv-#{@suffix}")

    patch "/playbooks/#{pb.id}/move_group", params: { project_group_id: g.id }
    assert_response :success
    assert_equal g.id, pb.reload.project_group_id
    assert_match(%(target="playbooks-tree-wrap"), @response.body)
  end

  test "корневые группы в дереве отсортированы по алфавиту" do
    ProjectGroup.create!(name: "zzz-#{@suffix}", kind: "play")
    ProjectGroup.create!(name: "aaa-#{@suffix}", kind: "play")

    get plays_path
    assert_response :success
    a_pos = @response.body.index(%(>aaa-#{@suffix}</span>))
    z_pos = @response.body.index(%(>zzz-#{@suffix}</span>))
    assert a_pos && z_pos, "группы не найдены в дереве"
    assert a_pos < z_pos, "корневые группы должны идти по алфавиту"
  end

  test "в теле группы подгруппы идут первыми, по алфавиту; счётчик учитывает подгруппы" do
    root = ProjectGroup.create!(name: "ord-#{@suffix}", kind: "play")
    sub_b = ProjectGroup.create!(name: "ordb-#{@suffix}", kind: "play", parent_id: root.id)
    sub_a = ProjectGroup.create!(name: "orda-#{@suffix}", kind: "play", parent_id: root.id)
    Play.create!(name: "pl-root-#{@suffix}", os_type: "ubuntu", content: "---\n", project_group_id: root.id)
    Play.create!(name: "pl-sub-#{@suffix}", os_type: "ubuntu", content: "---\n", project_group_id: sub_a.id)

    get plays_path
    assert_response :success

    # Подгруппы — вверху тела группы и по алфавиту (до прямых записей).
    a_pos = @response.body.index(%(>orda-#{@suffix}</span>))
    b_pos = @response.body.index(%(>ordb-#{@suffix}</span>))
    pl_pos = @response.body.index("pl-root-#{@suffix}")
    assert a_pos && b_pos && pl_pos, "подгруппы и запись не найдены в дереве"
    assert a_pos < b_pos, "подгруппы должны идти по алфавиту"
    assert [a_pos, b_pos].max < pl_pos, "подгруппы должны быть вверху тела группы (до записей)"

    # Бейдж — общее число записей со всеми подгруппами: 1 прямая + 1 в подгруппе.
    doc = Nokogiri::HTML(@response.body)
    badge = doc.at_css(".ba-tree-node[data-group-id='#{root.id}'] .ba-group-label .badge")
    assert_equal "2", badge.text.strip, "счётчик группы должен включать записи подгрупп"
  end
end
