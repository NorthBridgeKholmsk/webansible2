Rails.application.routes.draw do
  root "dashboard#index"

  # Синхронизация с Zabbix (стриминг прогресса в JSON-lines) — только админы.
  post "dashboard/zabbix_sync", to: "dashboard#zabbix_sync", as: :zabbix_sync

  # Отмена идущей синхронизации (кнопка «Отменить» в модалке) — только админы.
  post "dashboard/zabbix_sync/cancel", to: "dashboard#zabbix_sync_cancel", as: :zabbix_sync_cancel

  # Разрешение конфликта IP из модалки: применить к старому хосту имя/тип/ОС/роли/org узла Zabbix.
  post "dashboard/zabbix_sync/resolve_ip_conflict", to: "dashboard#resolve_ip_conflict", as: :zabbix_resolve_ip_conflict

  resources :sessions, only: [:new, :create, :destroy]
  delete "logout", to: "sessions#destroy"

  resources :organizations, only: [:index, :show, :new, :create, :edit, :update, :destroy]
  resources :hosts, only: [:index, :show, :new, :create, :edit, :update, :destroy]
  # Запасной маршрут: если _method=patch не дошёл (Turbo/браузер) — POST /hosts/:id
  # тоже должен попадать в update, иначе Rails отдаёт 404 (для POST у hosts/:id маршрута нет).
  post "hosts/:id", to: "hosts#update"

  # Общие переменные — плоский список для всех хостов (пакетное сохранение).
  get "common-variables", to: "common_variables#index", as: :common_variables
  patch "common-variables", to: "common_variables#update"

  resources :plays, only: [:index, :show, :new, :create, :edit, :update, :destroy]
  # Drag&drop в списке плеев: перенос записи в группу/подгруппу или без группы.
  patch "plays/:id/move_group", to: "plays#move_group", as: :play_move_group
  # Плейбуки — конструктор из плеев с ветвлением по ОС (см. PlaybooksController).
  resources :playbooks, only: [:index, :show, :new, :create, :edit, :update, :destroy]
  patch "playbooks/:id/move_group", to: "playbooks#move_group", as: :playbook_move_group
  # Файлы — дистрибутивные ассеты плейбуков: дерево групп + загрузка с компьютера.
  resources :files, only: [:index, :show, :create, :edit, :update, :destroy]
  # Drag&drop в списке файлов: перенос записи в группу/подгруппу или без группы.
  patch "files/:id/move_group", to: "files#move_group", as: :file_move_group
  # Скачивание файла с сервера (оригинальное имя).
  get "files/:id/download", to: "files#download", as: :file_download
  # Группы (папки) проекта для плеев/плейбуков — инлайн-создание/переименование/удаление.
  resources :project_groups, only: [:create, :update, :destroy]

  resources :users, only: [:index, :new, :create, :edit, :update, :destroy]

  # JSON API с Bearer-аутентификацией: логин → короткоживущий токен; списки плеев и плейбуков.
  namespace :api do
    post "login", to: "sessions#create", as: :login
    get "plays", to: "plays#index"
    get "playbooks", to: "playbooks#index"
    # Запуск плея/плейбука на одном хосте: блокирующий вызов с выводом выполнения
    # + опрос статуса/вывода идущего или завершённого запуска.
    post "runs", to: "runs#create"
    get "runs/:id", to: "runs#show"
    # Переменные плея/плейбука по имени (список со значениями).
    get "variables", to: "variables#show"
  end

  # Генерация долгоживущего API-ключа (показывается один раз) — из формы пользователя.
  post "users/:id/api_key", to: "users#generate_api_key", as: :user_api_key

  # История запусков: список с датой/временем, пользователем и статусом;
  # клик по строке — страница запуска (/runs/:id) с выводом.
  get "runs", to: "runs#index", as: :run_history

  get "run", to: "runs#new", as: :new_run
   post "run", to: "runs#create", as: :run
  # JSON-список переменных плея (fetch при выборе на странице запуска).
  get "run/variables", to: "runs#variables", as: :run_variables

  # Результаты запусков: страница с live-выводом + endpoint опроса новых кусков лога.
  get "runs/:id/output", to: "runs#output", as: :run_output
  # Прерывание идущего запуска (кнопка «Прервать») — см. RunsController#cancel.
  post "runs/:id/cancel", to: "runs#cancel", as: :run_cancel
  get "runs/:id", to: "runs#show", as: :run_show

  get "settings", to: "settings/application#show"
  patch "settings", to: "settings/application#update"

  get "settings/options/new/:category", to: "settings/application#edit_option", as: :edit_option, constraints: { category: %r{type|role|os_type} }
  patch "settings/options/:category", to: "settings/application#update_option", as: :update_option, constraints: { category: %r{type|role|os_type} }
end
