require "test_helper"

# Плеи: типа и привязки к организациям нет — создание работает без них,
# в списке и форме соответствующих полей нет.
class PlaysTest < ActionDispatch::IntegrationTest
  setup do
    User.find_or_create_by!(login: "admin") do |user|
      user.password = "admin"
      user.password_confirmation = "admin"
      user.role = "admin"
      user.active = true
    end
    post sessions_path, params: { login: "admin", password: "admin" }
    assert_response :redirect
  end

  test "плей создаётся без типа и организации" do
    name = "pl-#{SecureRandom.hex(3)}"
    post plays_path, params: { play: { name: name, os_type: "ubuntu", content: "---\n" } }
    assert_response :redirect
    pl = Play.find_by(name: name)
    assert_not_nil pl
  end

  test "список и форма не содержат типа и организации" do
    get plays_path
    assert_response :success
    assert_no_match(%(name="play[type]"), @response.body)
    assert_no_match(/organization_id/, @response.body)

    get new_play_path
    assert_response :success
    assert_no_match(%(name="play[type]"), @response.body)
    assert_no_match(%(name="play[organization_id]"), @response.body)
  end

  # Кнопка «Вставить путь к файлу» показывает только записи с реальным файлом на
  # диске (legacy-записи без бинарника в списке не появляются).
  test "форма плея предлагает вставить путь к файлу" do
    pl = Play.create!(name: "pl-pick-#{SecureRandom.hex(3)}", os_type: "ubuntu", content: "---\n")
    fe = FileEntry.create!(name: "cert-#{SecureRandom.hex(3)}.crt")
    tmp = Tempfile.new(["ba-play-pick-", ".crt"])
    tmp.write("dummy-cert"); tmp.close
    fe.store_upload!(Rack::Test::UploadedFile.new(tmp.path, "application/x-x509-ca-cert", true, original_filename: "ca.crt"))
    fe.save!
    FileEntry.create!(name: "legacy-#{SecureRandom.hex(3)}")

    get edit_play_path(pl)
    assert_response :success
    assert_match(%(id="play-file-picker-modal"), @response.body)
    assert_match(%(data-bs-target="#play-file-picker-modal"), @response.body)
    assert_match("data-file-path=\"#{fe.disk_path}\"", @response.body)
    # В списке ровно один файл — legacy-запись без диска не попала.
    assert_equal 1, @response.body.scan(/data-file-path="/).size

    fe.destroy!
  end

  test "кнопка вставки пути скрыта, когда файлов на диске нет" do
    pl = Play.create!(name: "pl-nopick-#{SecureRandom.hex(3)}", os_type: "ubuntu", content: "---\n")
    get edit_play_path(pl)
    assert_response :success
    assert_no_match(/play-file-picker-modal/, @response.body)
  end

  # Подсветка YAML (CodeMirror): layout подключает библиотеку, форма несёт
  # textarea, который app.js превращает в редактор.
  test "форма плея содержит ассеты CodeMirror" do
    pl = Play.create!(name: "pl-cm-#{SecureRandom.hex(3)}", os_type: "ubuntu", content: "---\n")
    get edit_play_path(pl)
    assert_response :success
    assert_match(%r{/vendor/codemirror/lib/codemirror\.js}, @response.body)
    assert_match(%r{/vendor/codemirror/mode/yaml/yaml\.js}, @response.body)
    assert_match(%r{/vendor/codemirror/lib/codemirror\.css}, @response.body)
    assert_match(%(id="play_content"), @response.body)

    get new_play_path
    assert_response :success
    assert_match(%(id="play_content"), @response.body)

    # Страница просмотра: read-only подсветка того же содержимого.
    get play_path(pl)
    assert_response :success
    assert_match(%(id="play_content_view"), @response.body)
  end
end
