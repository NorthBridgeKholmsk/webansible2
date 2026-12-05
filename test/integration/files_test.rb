require "test_helper"
require "tempfile"

# Вкладка «Файлы» (дистрибутивные ассеты плейбуков):
# - загрузка с компьютера multipart-формой: бинарник на диске в storage/files/,
#   в БД — size/MIME/оригинальное имя; отображаемое имя по умолчанию — имя файла;
# - единое дерево групп kind "file": корневые группы по алфавиту, счётчик с учётом
#   подгрупп; группы других списков (play/playbook) в него не попадают;
# - drag&drop move_group: только группы файлов, можно снять группу, ответ заменяет
#   обёртку #files-tree-wrap;
# - скачивание возвращает исходные байты и оригинальное имя; повторная загрузка
#   заменяет файл на диске; удаление снимает и запись БД, и файл с диска;
# - legacy-запись без файла на диске показывает текст из БД.
class FilesTest < ActionDispatch::IntegrationTest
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

  teardown do
    # Убираем тестовые файлы с диска (на случай, если запись не удалена в тесте).
    Dir.glob(FileEntry.storage_root.join("*-#{@suffix}-*")).each { |f| File.delete(f) } if defined?(@suffix)
  end

  def upload_file(filename:, content: "hello files\n", type: "text/plain", name: nil, group_id: nil)
    tmp = Tempfile.new(["ba-files-#{@suffix}-", ".txt"])
    tmp.binmode
    tmp.write(content)
    tmp.close
    params = { file_entry: { upload: Rack::Test::UploadedFile.new(tmp.path, type, true, original_filename: filename) } }
    params[:file_entry][:name] = name if name
    params[:file_entry][:project_group_id] = group_id.to_s if group_id
    post files_path, params: params
  ensure
    tmp&.unlink
  end

  def uploaded_entry(name)
    FileEntry.find_by!(name: name)
  end

  test "загрузка создаёт файл на диске и запись БД с метаданными" do
    content = "binary \xC3\xA9 payload\n"
    upload_file(filename: "setup-#{@suffix}.sh", type: "application/x-sh", content: content)
    assert_response :redirect

    entry = uploaded_entry("setup-#{@suffix}.sh")
    # Отображаемое имя по умолчанию — оригинальное имя файла.
    assert_equal "setup-#{@suffix}.sh", entry.original_filename
    assert_equal content.bytesize, entry.size
    assert_equal "application/x-sh", entry.mime_type

    disk = entry.disk_path
    refute_nil disk, "файл должен лежать на диске"
    assert File.exist?(disk)
    assert_equal content.b, File.binread(disk)
    # Путь — относительный от storage, с id записи и безопасным именем.
    assert_match(%r{\Afiles/#{entry.id}-setup-#{@suffix}\.sh\z}, entry.path)

    get files_path
    assert_response :success
    assert_match "setup-#{@suffix}.sh", @response.body
  end

  test "отображаемое имя можно задать в форме" do
    upload_file(filename: "orig-#{@suffix}.txt", name: "custom-#{@suffix}")
    entry = uploaded_entry("custom-#{@suffix}")
    assert_equal "orig-#{@suffix}.txt", entry.original_filename
  end

  test "загрузка без файла отклоняется" do
    post files_path, params: { file_entry: { name: "nope-#{@suffix}" } }
    assert_response :redirect
    follow_redirect!
    assert_match /Выберите файл/, @response.body
    assert_nil FileEntry.find_by(name: "nope-#{@suffix}")
  end

  test "в списке есть диалог загрузки и инлайн-создание группы kind file" do
    get files_path
    assert_response :success
    assert_match %(id="file-upload-modal"), @response.body
    assert_match(/<input type="file" name="file_entry\[upload\]"/, @response.body)
    # Инлайн-форма корневой группы скрывает kind=file (порядок атрибутов не важен).
    hidden = Nokogiri::HTML(@response.body).at_css('input[name="project_group[kind]"]')
    assert_equal "file", hidden&.[]("value")
  end

  test "дерево показывает группы kind file по алфавиту со счётчиком подгрупп" do
    root = ProjectGroup.create!(name: "froot-#{@suffix}", kind: "file")
    sub_a = ProjectGroup.create!(name: "faa-#{@suffix}", kind: "file", parent_id: root.id)
    sub_b = ProjectGroup.create!(name: "fbb-#{@suffix}", kind: "file", parent_id: root.id)
    # Группа плеев с тем же именем — в список файлов не попадает.
    ProjectGroup.create!(name: "froot-#{@suffix}", kind: "play")

    upload_file(filename: "fa-#{@suffix}.txt", group_id: sub_a.id)
    upload_file(filename: "fb-#{@suffix}.txt", group_id: root.id)
    upload_file(filename: "fc-#{@suffix}.txt", group_id: sub_b.id)

    get files_path
    assert_response :success
    # Дерево файлов со своей сеткой колонок и обёрткой для turbo-stream.
    assert_match %(ba-tree--file), @response.body
    assert_match %(id="files-tree-wrap"), @response.body
    # Имя группы плеев не дублируется: в дереве файлов один такой узел.
    assert_equal 1, @response.body.scan(%(>froot-#{@suffix}</span>)).size

    doc = Nokogiri::HTML(@response.body)
    a_pos = @response.body.index(%(>faa-#{@suffix}</span>))
    b_pos = @response.body.index(%(>fbb-#{@suffix}</span>))
    assert a_pos && b_pos, "подгруппы не найдены в дереве"
    assert a_pos < b_pos, "подгруппы должны идти по алфавиту"
    # Счётчик с учётом подгрупп: 1 прямая + 2 в подгруппах.
    badge = doc.at_css(".ba-tree-node[data-group-id='#{root.id}'] .ba-group-label .badge")
    assert_equal "3", badge.text.strip, "счётчик группы должен включать записи подгрупп"

    # Строка файла: ссылка на show, человекочитаемый размер, кнопка скачивания.
    entry = uploaded_entry("fb-#{@suffix}.txt")
    start = @response.body.index(%(data-record-id="#{entry.id}"))
    refute_nil start, "строка файла не найдена в дереве"
    row_html = @response.body[start, 800]
    assert_match %(class="text-decoration-none" href="/files/#{entry.id}"), row_html
    assert_match %(href="/files/#{entry.id}/download"), row_html
    # Размер тем же хелпером, что и в partial (12 байт).
    size_label = Class.new { include ActiveSupport::NumberHelper }.new.number_to_human_size("hello files\n".bytesize)
    assert_match size_label, row_html
  end

  test "move_group переносит файл в группу файлов и снимает группу" do
    g = ProjectGroup.create!(name: "mvfg-#{@suffix}", kind: "file")
    upload_file(filename: "mvf-#{@suffix}.txt")
    entry = uploaded_entry("mvf-#{@suffix}.txt")

    patch "/files/#{entry.id}/move_group", params: { project_group_id: g.id }
    assert_response :success
    assert_equal g.id, entry.reload.project_group_id
    # Ответ заменяет обёртку дерева (дерево + подсказка — без дублей).
    assert_match %(target="files-tree-wrap"), @response.body
    assert_equal 1, @response.body.scan("Перетащите запись").size

    patch "/files/#{entry.id}/move_group", params: { project_group_id: "" }
    assert_response :success
    assert_nil entry.reload.project_group_id
  end

  test "move_group отклоняет группы других списков и несуществующую" do
    play_g = ProjectGroup.create!(name: "mvpl-#{@suffix}", kind: "play")
    pb_g = ProjectGroup.create!(name: "mvpb-#{@suffix}", kind: "playbook")
    upload_file(filename: "mvk-#{@suffix}.txt")
    entry = uploaded_entry("mvk-#{@suffix}.txt")

    patch "/files/#{entry.id}/move_group", params: { project_group_id: play_g.id }
    assert_response :unprocessable_entity
    assert_nil entry.reload.project_group_id, "файл не должен попасть в группу плеев"

    patch "/files/#{entry.id}/move_group", params: { project_group_id: pb_g.id }
    assert_response :unprocessable_entity
    assert_nil entry.reload.project_group_id

    patch "/files/#{entry.id}/move_group", params: { project_group_id: 9_999_999 }
    assert_response :unprocessable_entity
    assert_nil entry.reload.project_group_id
  end

  test "скачивание возвращает исходные байты и оригинальное имя" do
    content = "download me \xE2\x9C\x93\n"
    upload_file(filename: "dl-#{@suffix}.bin", type: "application/octet-stream", content: content)
    entry = uploaded_entry("dl-#{@suffix}.bin")

    get "/files/#{entry.id}/download"
    assert_response :success
    assert_equal content.b, @response.body
    assert_match(/attachment; filename="dl-#{@suffix}\.bin"/, @response.headers["Content-Disposition"])
  end

  test "обновление переименовывает файл и меняет группу без замены бинарника" do
    g = ProjectGroup.create!(name: "upd-#{@suffix}", kind: "file")
    upload_file(filename: "upf-#{@suffix}.txt", content: "same bytes\n")
    entry = uploaded_entry("upf-#{@suffix}.txt")
    old_path = entry.path

    patch "/files/#{entry.id}", params: { file_entry: { name: "renamed-#{@suffix}", project_group_id: g.id } }
    assert_response :redirect
    entry.reload
    assert_equal "renamed-#{@suffix}", entry.name
    assert_equal g.id, entry.project_group_id
    # Бинарник не тронут.
    assert_equal old_path, entry.path
    assert_equal "same bytes\n", File.binread(entry.disk_path)
  end

  test "повторная загрузка заменяет файл на диске" do
    upload_file(filename: "rep-#{@suffix}.txt", content: "v1\n")
    entry = uploaded_entry("rep-#{@suffix}.txt")
    old_disk = entry.disk_path

    tmp = Tempfile.new(["ba-files-#{@suffix}-re", ".txt"])
    tmp.binmode
    tmp.write("v2 longer content\n")
    tmp.close
    patch "/files/#{entry.id}", params: { file_entry: { name: entry.name, upload: Rack::Test::UploadedFile.new(tmp.path, "text/plain", true) } }
    assert_response :redirect
    tmp.unlink

    entry.reload
    refute_equal old_disk, entry.disk_path, "новый файл — новый путь на диске"
    assert_equal "v2 longer content\n", File.binread(entry.disk_path)
    assert_equal "v2 longer content\n".bytesize, entry.size
    refute File.exist?(old_disk), "старый файл должен быть удалён с диска"
  end

  test "удаление снимает запись БД и файл с диска" do
    upload_file(filename: "del-#{@suffix}.txt")
    entry = uploaded_entry("del-#{@suffix}.txt")
    disk = entry.disk_path
    assert File.exist?(disk)

    delete "/files/#{entry.id}"
    assert_response :redirect
    assert_nil FileEntry.find_by(id: entry.id)
    refute File.exist?(disk), "файл должен быть удалён с диска"
  end

  test "legacy-запись без файла на диске показывает текст из БД" do
    entry = FileEntry.create!(name: "legacy-#{@suffix}", content: "legacy text", mime_type: "text/plain")
    get "/files/#{entry.id}"
    assert_response :success
    assert_match %(class="mb-0 p-3 ba-content-pre"), @response.body
    assert_match "legacy text", @response.body
  end
end