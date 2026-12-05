# WebAnsible 2 — v0.1

Веб-интерфейс для запуска Ansible-плеев из браузера: управление
организациями и хостами, переменными (в том числе зашифрованными),
плеями и плейбуками; запуск задач с живым выводом.

## Возможности

- Организации и хосты — вручную или синхронизацией из Zabbix;
- Общие переменные + переменные организаций; чувствительные значения
  хранятся в зашифрованном виде (AES-256-GCM);
- Плеи и файлы хранятся в базе данных — раскладывать их по диску не нужно;
- Плейбуки — конструктор из плеев: ветвления по типу ОС (выбор в модалке,
  два ветвления с одной ОС создать нельзя), внутри каждого ветвления
  упорядоченный список плеев, отфильтрованный по ОС; порядок меняется
  перетаскиванием строк, смена ОС ветвления очищает его список плеев.
  Плейбук запускается как единый multi-play YAML: каждый блок каждого плея
  получает `hosts:` = ОС своего ветвления, а инвентарь дополняется
  children-группами по ОС (хосты при этом остаются в `all`, чтобы плеи с
  «hosts: all» работали как раньше). Совпадение хоста с ветвлением — точное
  равенство `host.os_type == os_type ветвления`; YAML-якоря/алиасы в
  содержимом плеев не поддерживаются (сборка отклонит такой плей);
- Запуски с живым выводом, статусами, логами и историей запусков;
- Интеграция Zabbix: синхронизация хостов с прогрессом прямо в UI;
- JSON API для интеграций (Bearer-аутентификация): логин → короткоживущий
  токен, долгоживущие ключи пользователей, списки плеев и плейбуков, переменные
  плея/плейбука по имени, запуск плея/плейбука на хосте с выводом выполнения —
  [docs/API.md](docs/API.md);
- Роли `admin` / `editor`, темы light/dark.

Стек: Ruby 3.0 · Rails 7.0 · Puma · SQLite3 · importmap + Turbo/Stimulus.

## Быстрый старт

Полная инструкция — [docs/INSTALL.md](docs/INSTALL.md) (systemd, Ansible,
become-плагин для sudo-rs).

```bash
git clone https://github.com/NorthBridgeKholmsk/webansible2.git /opt/webansible2
cd /opt/webansible2
bundle install
bin/rails db:prepare   # создаёт БД и применяет миграции (SQLite)
bin/rails db:seed      # создаёт пользователя admin/admin — сразу смените пароль!
# systemd-юнит и запуск — см. docs/INSTALL.md, раздел 3
```

## Структура проекта

- `app/models` — User, Organization, Host, Variable, Play, Playbook, FileEntry,
  Run, Setting, ZabbixOption, ApiToken (API-токены);
- `app/controllers`, `app/views` — UI (ERB + Turbo);
- `app/services` — запуск задач (`RunLauncher`), сборка плейбуков в
  multi-play YAML (`PlaybookAssembler`), разбор переменных из плея
  (`PlayVariableParser`), сборка переменных (`RunVariables`), шифрование
  значений (`VariableCipher`), клиент и синхронизатор Zabbix;
- `lib/settings/app_config.rb` — настройки приложения (credentials/ENV);
- `extras/ansible/plugins/become/sudo.py` — become-плагин, совместимый с
  sudo-rs (Ubuntu 26.04+).

## Тесты

```bash
cd /opt/webansible2 && bin/rails test < /dev/null   # ~125 тестов, ~30 c
```
