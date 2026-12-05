require "test_helper"

class DashboardZabbixSyncTest < ActionDispatch::IntegrationTest
  setup do
    User.find_or_create_by!(login: "admin") do |user|
      user.password = "admin"
      user.password_confirmation = "admin"
      user.role = "admin"
      user.active = true
    end

    User.find_or_create_by!(login: "editor") do |user|
      user.password = "editor"
      user.password_confirmation = "editor"
      user.role = "editor"
      user.active = true
    end

    # Опции категорий, чтобы Syncer мог построить group_ids.
    ZabbixOption.find_or_create_by!(category: "type", value: "Web-servers", label: "Web-серверы").update_columns(enabled: true)
    Setting.find_or_initialize_by(key: "zabbix_url").update(value: "https://zbx.local")
    Setting.find_or_initialize_by(key: "zabbix_api_key").update(value: "ciphertext-placeholder")
  end

  test "админ запускает синхронизацию и получает поток JSON-lines" do
    post sessions_path, params: { login: "admin", password: "admin" }
    assert_response :redirect

    post zabbix_sync_path
    assert_response :success
    # Тело — поток JSON-lines: шаги processed/total и финальная сводка с done.
    assert_match(/("processed"|"total"|processed)/, @response.body)
  end

  test "не-админ не может запустить синхронизацию" do
    post sessions_path, params: { login: "editor", password: "editor" }
    assert_response :redirect

    post zabbix_sync_path
    assert_response :redirect
    assert_equal root_url, @response.location
  end

  test "админ может запросить отмену синхронизации" do
    begin
      post sessions_path, params: { login: "admin", password: "admin" }
      assert_response :redirect

      post zabbix_sync_cancel_path
      assert_response :success
      assert_equal({ "cancelled" => true }, JSON.parse(@response.body))
    ensure
      # Не оставлять флаг отмены для других тестов.
      Zabbix::Syncer.finish_sync!
    end
  end

  test "не-админ не может запросить отмену синхронизации" do
    post sessions_path, params: { login: "editor", password: "editor" }
    assert_response :redirect

    post zabbix_sync_cancel_path
    assert_response :redirect
    assert_equal root_url, @response.location
  end

  test "повторный запуск во время синхронизации не стартует новую" do
    begin
      post sessions_path, params: { login: "admin", password: "admin" }
      assert_response :redirect

      # Имитируем идущую синхронизацию из другой вкладки.
      Zabbix::Syncer.try_begin_sync!
      post zabbix_sync_path
      assert_response :success
      lines = @response.body.strip.split("\n").map { |l| JSON.parse(l) }
      assert_match(/Синхронизация уже выполняется/, @response.body)
      assert_equal "Синхронизация уже выполняется", lines.first["message"]
      assert lines.last["done"]
    ensure
      Zabbix::Syncer.finish_sync!
    end
  end

  # --- Разрешение конфликта IP (кнопка «Заменить имя» в модалке) ---

  def make_conflict_host(name: "s-old.rubin", ip: "10.5.5.5")
    org = Organization.find_or_create_by!(name: "rubin") { |o| o.source = "manual" }
    host = Host.create!(
      name: name, ip: ip, login: "root", password: "old-pass",
      type: "Web-servers", os_type: "Linux-OS", role: ["Frontend-role"],
      organization: org, source: "zabbix"
    )
    host.variables.create!(name: "ansible_password", value: "old-secret")
    host
  end

  test "админ разрешает конфликт IP: имя/тип/ОС/роли/org обновлены, логин и переменные нет" do
    post sessions_path, params: { login: "admin", password: "admin" }
    assert_response :redirect

    host = make_conflict_host
    old_org_id = host.organization_id

    post zabbix_resolve_ip_conflict_path, params: {
      old_host_id: host.id, ip: "10.5.5.5", new_name: "s-new.rubin2",
      type: "DB-servers", os_type: "Windows", role: ["Data-role"], org_name: "rubin2"
    }, as: :json

    assert_response :success
    body = JSON.parse(@response.body)
    assert body["ok"]
    assert_match(/Имя заменено/, body["message"])

    host.reload
    assert_equal "s-new.rubin2", host.name
    assert_equal "10.5.5.5", host.ip # IP не трогаем — он и есть причина конфликта
    assert_equal "root", host.login
    assert_equal "old-pass", host.password
    assert_equal "DB-servers", host.type
    assert_equal "Windows", host.os_type
    assert_equal ["Data-role"], host.role_array
    # Организации нет в БД — создаётся с источником zabbix.
    org = Organization.find(host.organization_id)
    assert_equal "rubin2", org.name
    assert_equal Organization::SOURCE_ZABBIX, org.source
    refute_equal old_org_id, host.organization_id

    var = Variable.for(host).find_by(name: "ansible_password")
    assert var
    assert_equal "old-secret", var.value
  end

  test "разрешение конфликта IP: существующая организация не дублируется" do
    post sessions_path, params: { login: "admin", password: "admin" }
    assert_response :redirect

    host = make_conflict_host
    existing = Organization.find_or_create_by!(name: "rubin2") { |o| o.source = "manual" }

    post zabbix_resolve_ip_conflict_path, params: {
      old_host_id: host.id, ip: "10.5.5.5", new_name: "s-new.rubin2", org_name: "rubin2"
    }, as: :json

    assert_response :success
    assert JSON.parse(@response.body)["ok"]
    assert_equal 1, Organization.where(name: "rubin2").count
    assert_equal existing.id, host.reload.organization_id
  end

  test "разрешение конфликта IP: IP не совпадает — 422 и хост не изменён" do
    post sessions_path, params: { login: "admin", password: "admin" }
    assert_response :redirect

    host = make_conflict_host

    post zabbix_resolve_ip_conflict_path, params: {
      old_host_id: host.id, ip: "9.9.9.9", new_name: "s-new.rubin2"
    }, as: :json

    assert_response :unprocessable_entity
    body = JSON.parse(@response.body)
    refute body["ok"]
    assert_match(/IP изменился/, body["error"])
    assert_equal "s-old.rubin", host.reload.name
  end

  test "разрешение конфликта IP: имя занято — 422 и хост не изменён" do
    post sessions_path, params: { login: "admin", password: "admin" }
    assert_response :redirect

    host = make_conflict_host
    other_org = Organization.find_or_create_by!(name: "other") { |o| o.source = "manual" }
    Host.create!(name: "s-new.rubin2", ip: "10.6.6.6", type: "Web-servers", os_type: "Linux-OS",
                 role: ["Data-role"], organization: other_org, source: "zabbix")

    post zabbix_resolve_ip_conflict_path, params: {
      old_host_id: host.id, ip: "10.5.5.5", new_name: "s-new.rubin2"
    }, as: :json

    assert_response :unprocessable_entity
    body = JSON.parse(@response.body)
    refute body["ok"]
    assert_match(/уже существует/, body["error"])
    assert_equal "s-old.rubin", host.reload.name
  end

  test "разрешение конфликта IP: хост не найден — 422" do
    post sessions_path, params: { login: "admin", password: "admin" }
    assert_response :redirect

    post zabbix_resolve_ip_conflict_path, params: {
      old_host_id: 999_999, ip: "10.5.5.5", new_name: "s-new.rubin2"
    }, as: :json

    assert_response :unprocessable_entity
    body = JSON.parse(@response.body)
    refute body["ok"]
    assert_match(/не найден/, body["error"])
  end

  test "разрешение конфликта IP: пустое новое имя — 422" do
    post sessions_path, params: { login: "admin", password: "admin" }
    assert_response :redirect

    host = make_conflict_host

    post zabbix_resolve_ip_conflict_path, params: {
      old_host_id: host.id, ip: "10.5.5.5", new_name: "   "
    }, as: :json

    assert_response :unprocessable_entity
    refute JSON.parse(@response.body)["ok"]
  end

  test "не-админ не может разрешить конфликт IP" do
    post sessions_path, params: { login: "editor", password: "editor" }
    assert_response :redirect

    host = make_conflict_host

    post zabbix_resolve_ip_conflict_path, params: {
      old_host_id: host.id, ip: "10.5.5.5", new_name: "s-new.rubin2"
    }, as: :json

    assert_response :redirect
    assert_equal root_url, @response.location
    assert_equal "s-old.rubin", host.reload.name
  end
end