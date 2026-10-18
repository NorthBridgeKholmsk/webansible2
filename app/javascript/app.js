// Поведение фронтенда WebAnsible: тема, сайдбар, формы, запуск плея.
(function () {
  "use strict";
  var THEME_KEY = "webansible-theme";
  var SIDEBAR_KEY = "webansible-sidebar";
  function ready(fn) {
    if (document.readyState !== "loading") { fn(); }
    else { document.addEventListener("DOMContentLoaded", fn); }
  }
  function onTurboLoad(fn) {
    ready(fn);
    document.addEventListener("turbo:load", fn);
    document.addEventListener("turbo:render", fn);
  }
  function setTheme(theme) {
    var html = document.documentElement;
    html.setAttribute("data-theme", theme);
    html.setAttribute("data-bs-theme", theme);
    var body = document.body;
    if (body) {
      body.setAttribute("data-theme", theme);
      body.setAttribute("data-bs-theme", theme);
    }
    var btn = document.getElementById("theme-toggle");
    if (btn) {
      var icon = btn.querySelector("i");
      if (icon) {
        icon.className = theme === "dark" ? "bi bi-sun-fill" : "bi bi-moon-stars-fill";
      } else {
        btn.textContent = theme === "dark" ? "\u2600" : "\uD83C\uDF19";
      }
      btn.setAttribute("aria-label", "Switch theme");
    }
  }
  function setServerTheme(theme) {
    // Сохранить выбранную тему в глобальные настройки (БД),
    // чтобы layout применил её при следующей загрузке страницы.
    var token = document.querySelector('meta[name="csrf-token"]');
    var fd = new FormData();
    fd.append("_method", "patch");
    fd.append("authenticity_token", token ? token.getAttribute("content") : "");
    fd.append("settings[theme]", theme);
    fetch("/settings", {
      method: "POST",
      headers: { "X-Requested-With": "XMLHttpRequest" },
      body: fd,
      redirect: "follow"
    }).then(function() {}).catch(function() {});
  }
  function initTheme() {
    // Источник — сервер: layout уже применил сохранённую в БД тему.
    // Затем локальное сохранённое предпочтение, затем автоопределение.
    var fromServer = document.documentElement.getAttribute("data-theme");
    var initial = fromServer || localStorage.getItem(THEME_KEY) ||
      (window.matchMedia && window.matchMedia("(prefers-color-scheme: dark)").matches ? "dark" : "light");
    setTheme(initial);
    var btn = document.getElementById("theme-toggle");
    if (btn) {
      function onToggleTheme() {
        var next = document.documentElement.getAttribute("data-theme") === "dark" ? "light" : "dark";
        setTheme(next);
        localStorage.setItem(THEME_KEY, next);
        setServerTheme(next);
      }
      if (btn.__baThemeToggle) { btn.removeEventListener("click", btn.__baThemeToggle); }
      btn.__baThemeToggle = onToggleTheme;
      btn.addEventListener("click", onToggleTheme);
    }
  }
  function initSidebar() {
    var sidebar = document.getElementById("sidebar");
    var toggle = document.getElementById("sidebar-toggle");
    if (!sidebar || !toggle) return;
    if (localStorage.getItem(SIDEBAR_KEY) === "collapsed") {
      sidebar.classList.add("collapsed");
      document.body.classList.add("sidebar-collapsed");
    }
    function onToggle() {
      var collapsed = sidebar.classList.contains("collapsed");
      sidebar.classList.toggle("collapsed", !collapsed);
      document.body.classList.toggle("sidebar-collapsed", !collapsed);
      localStorage.setItem(SIDEBAR_KEY, collapsed ? "expanded" : "collapsed");
    }
    if (toggle.__baToggle) { toggle.removeEventListener("click", toggle.__baToggle); }
    toggle.__baToggle = onToggle;
    toggle.addEventListener("click", onToggle);
  }
  function initSubmenu() {
    document.querySelectorAll(".nav-group").forEach(function (group) {
      var title = group.querySelector(".nav-group-title");
      var key = "webansible-group-" + (group.getAttribute("data-group") || "x");
      if (localStorage.getItem(key) === "open") { group.classList.add("open"); }
      if (group.querySelector(".nav-link.active")) { group.classList.add("open"); }
      if (title) {
        function open(e) {
          e.preventDefault();
          var willOpen = !group.classList.contains("open");
          group.classList.toggle("open", willOpen);
          localStorage.setItem(key, willOpen ? "open" : "closed");
        }
        function onKey(e) {
          if (e.key === "Enter" || e.key === " ") { open(e); }
        }
        if (group.__baOpen) { title.removeEventListener("click", group.__baOpen); }
        if (group.__baKey) { title.removeEventListener("keydown", group.__baKey); }
        group.__baOpen = open;
        group.__baKey = onKey;
        title.addEventListener("click", open);
        title.addEventListener("keydown", onKey);
      }
    });
  }
  function updateSelection(table) {
    if (!table) return;
    var rows = table.querySelectorAll("tbody .row-select");
    var checked = table.querySelectorAll("tbody .row-select:checked");
    var badge = table.querySelector(".selected-count");
    var delBtn = table.querySelector(".delete-selected");
    if (badge) badge.textContent = String(checked.length);
    if (delBtn) delBtn.disabled = checked.length === 0;
    var header = table.querySelector("thead .select-all");
    if (header) { header.checked = rows.length > 0 && rows.length === checked.length; }
  }
  function initSelectAll() {
    document.querySelectorAll("thead .select-all").forEach(function (header) {
      header.addEventListener("change", function () {
        var table = header.closest("table");
        table.querySelectorAll("tbody .row-select").forEach(function (c) {
          c.checked = header.checked;
        });
        updateSelection(table);
      });
    });
    document.querySelectorAll("tbody .row-select").forEach(function (cell) {
      cell.addEventListener("change", function () {
        updateSelection(cell.closest("table"));
      });
    });
  }
  var currentAction = null;
  var currentParam = "record";
  function openForm(action, param, record) {
    currentAction = action;
    currentParam = param || "record";
    var form = document.getElementById("record-form");
    if (!form) return;
    form.dataset.edit = record ? "true" : "false";
    form.action = action;
    form.reset();
    if (record) {
      var ids = form.querySelectorAll("[data-field]");
      ids.forEach(function (el) {
        var key = el.getAttribute("data-field");
        if (record[key] !== undefined) el.value = record[key] || "";
      });
      populateVariables(record.variables || []);
    }
    showModal();
  }
  function populateVariables(variables) {
    var container = document.getElementById("variables-container");
    if (!container) return;
    container.innerHTML = "";
    variables.forEach(function (v) {
      addVariableRow(v.name || "", v.value || "");
    });
    if (variables.length === 0) { addVariableRow("", ""); }
  }
  function addVariableRow(name, value) {
    var container = document.getElementById("variables-container");
    if (!container) return;
    var row = document.createElement("div");
    row.className = "variable-row mb-2 row g-2";
    var nameInput = document.createElement("input");
    nameInput.type = "text";
    nameInput.className = "form-control";
    nameInput.placeholder = "Variable name";
    nameInput.name = currentParam + "[variables_attributes][][name]";
    nameInput.value = name;
    var valueInput = document.createElement("input");
    valueInput.type = "text";
    valueInput.className = "form-control";
    valueInput.placeholder = "Value";
    valueInput.name = currentParam + "[variables_attributes][][value]";
    valueInput.value = value;
    var removeBtn = document.createElement("button");
    removeBtn.type = "button";
    removeBtn.className = "btn btn-outline-danger";
    removeBtn.textContent = "\u2715";
    removeBtn.addEventListener("click", function () { row.remove(); });
    row.appendChild(nameInput);
    row.appendChild(valueInput);
    row.appendChild(removeBtn);
    container.appendChild(row);
  }
  function showModal() {
    var el = document.getElementById("record-modal");
    if (!el || typeof bootstrap === "undefined") return;
    var modal = new bootstrap.Modal(el);
    modal.show();
  }
  function submitForm() {
    if (!currentAction) return;
    var form = document.getElementById("record-form");
    var methodField = form.querySelector("input[name=\"_method\"]");
    if (!methodField) {
      methodField = document.createElement("input");
      methodField.type = "hidden";
      methodField.name = "_method";
      form.appendChild(methodField);
    }
    methodField.value = form.dataset.edit === "true" ? "patch" : "";
    form.action = currentAction;
    form.method = "post";
    form.submit();
  }
  function bindModalButtons() {
    document.querySelectorAll("[data-modal-new]").forEach(function (btn) {
      btn.addEventListener("click", function (e) {
        e.preventDefault();
        var record = btn.getAttribute("data-modal-record");
        openForm(btn.getAttribute("data-modal-new"), btn.getAttribute("data-modal-param") || "record", record && JSON.parse(record));
      });
    });
    document.querySelectorAll("[data-modal-edit]").forEach(function (btn) {
      btn.addEventListener("click", function (e) {
        e.preventDefault();
        var record = btn.getAttribute("data-modal-record");
        openForm(btn.getAttribute("data-modal-edit"), btn.getAttribute("data-modal-param") || "record", record && JSON.parse(record));
      });
    });
    var saveBtn = document.getElementById("modal-save");
    if (saveBtn) saveBtn.addEventListener("click", function (e) {
      e.preventDefault();
      submitForm();
    });
  }
  function initDeleteSelected() {
    document.querySelectorAll(".delete-selected").forEach(function (btn) {
      btn.addEventListener("click", function () {
        var table = btn.closest("table");
        if (!table) return;
        var ids = [];
        table.querySelectorAll("tbody .row-select:checked").forEach(function (c) {
          ids.push(c.getAttribute("data-id"));
        });
        if (ids.length === 0) return;
        if (!confirm("Delete selected records?")) return;
        var form = document.createElement("form");
        form.method = "post";
        form.action = table.getAttribute("data-destroy-url");
        var token = document.querySelector("meta[name=\"csrf-token\"]");
        if (token) {
          var h = document.createElement("input");
          h.type = "hidden";
          h.name = "authenticity_token";
          h.value = token.getAttribute("content");
          form.appendChild(h);
        }
        ids.forEach(function (id) {
          var inp = document.createElement("input");
          inp.type = "hidden";
          inp.name = "ids[]";
          inp.value = id;
          form.appendChild(inp);
        });
        var m = document.createElement("input");
        m.type = "hidden";
        m.name = "_method";
        m.value = "delete";
        form.appendChild(m);
        document.body.appendChild(form);
        form.submit();
      });
    });
  }
  // Обработчик вложенных переменных на формах редактирования хоста и организации.
  // Кнопка «Добавить переменную» добавляет поле <prefix>[variables_attributes][N][...],
  // где prefix берётся из data-variable-prefix контейнера (host/organization).
  // Кнопка «Удалить» ставит _destroy=1 (Rails помечает запись к удалению).
  function bindEditVariables() {
    var container = document.getElementById("variables-container");
    if (!container) return;

    var prefix = container.getAttribute("data-variable-prefix") || "host";

    function nextIndex() {
      var max = -1;
      container.querySelectorAll('input[name*="variables_attributes"]').forEach(function (el) {
        var m = el.getAttribute("name").match(/variables_attributes\]\[(\d+)\]\[/);
        if (m && isFinite(parseInt(m[1], 10)) && parseInt(m[1], 10) > max) { max = parseInt(m[1], 10); }
      });
      return max + 1;
    }

    function buildRow(idx, destroyValue) {
      var row = document.createElement("div");
      // Та же структура, что у серверных строк (variables/_form_field.html.erb) — input-group.
      row.className = "variable-row input-group mb-2";
      var nameInput = document.createElement("input");
      nameInput.type = "text";
      nameInput.className = "form-control mb-2 me-1";
      nameInput.placeholder = "Имя переменной";
      nameInput.required = true;
      nameInput.name = prefix + "[variables_attributes][" + idx + "][name]";

      var valueInput = document.createElement("input");
      valueInput.type = "text";
      valueInput.className = "form-control mb-2 me-1";
      valueInput.placeholder = "Значение";
      valueInput.name = prefix + "[variables_attributes][" + idx + "][value]";

      // Чекбокс «зашифровать»: включён -> значение хранится в зашифрованном виде,
      // input становится password и очищается (plaintext не держим).
      var encryptedCheck = document.createElement("input");
      encryptedCheck.type = "checkbox";
      encryptedCheck.className = "variable-encrypted-check";
      encryptedCheck.title = "Хранить значение в зашифрованном виде (пароли, ключи)";
      encryptedCheck.name = prefix + "[variables_attributes][" + idx + "][encrypted]";
      var checkWrap = document.createElement("span");
      checkWrap.className = "input-group-text mb-2";
      checkWrap.appendChild(encryptedCheck);
      // Скрытое "0" перед чекбоксом: снятая галочка отправляет false.
      var encryptedHidden = document.createElement("input");
      encryptedHidden.type = "hidden";
      encryptedHidden.name = prefix + "[variables_attributes][" + idx + "][encrypted]";
      encryptedHidden.value = "0";

      var destroyInput = document.createElement("input");
      destroyInput.type = "hidden";
      destroyInput.name = prefix + "[variables_attributes][" + idx + "][_destroy]";
      destroyInput.value = destroyValue || "0";

      var removeBtn = document.createElement("button");
      removeBtn.type = "button";
      removeBtn.className = "btn btn-outline-danger mb-2 remove-variable";
      removeBtn.innerHTML = "<i class=\"bi bi-trash\"></i>";
      // Удаление обрабатывает делегированный onRemoveVariable на контейнере — один путь кода.

      row.appendChild(nameInput);
      row.appendChild(valueInput);
      row.appendChild(encryptedHidden);
      row.appendChild(checkWrap);
      row.appendChild(destroyInput);
      row.appendChild(removeBtn);
      bindEncryptedToggle(encryptedCheck, valueInput);
      return row;
    }

    // Переключение типа значения в строке: зашифрованная -> password, обычная -> text.
    // Значение НЕ очищаем: если оно было видно (plaintext-переменная), отметка
    // шифрования должна сохранить его уже в зашифрованном виде; для уже
    // зашифованных переменных действует правило «пусто = не менять» (guard модели).
    function bindEncryptedToggle(check, valueEl) {
      if (!check || !valueEl || check.__baEncBound) return;
      check.__baEncBound = true;
      check.addEventListener("change", function () {
        if (check.checked) {
          valueEl.type = "password";
          valueEl.placeholder = "Не изменять, если пусто";
          valueEl.autocomplete = "off";
        } else {
          valueEl.type = "text";
          valueEl.placeholder = "Значение";
        }
      });
    }

    // Серверные строки (variables/_form_field.html.erb) — навешиваем то же
    // переключение на уже отрисованные чекбоксы.
    container.querySelectorAll(".variable-encrypted-check").forEach(function (check) {
      var row = check.closest(".variable-row");
      if (!row) return;
      bindEncryptedToggle(check, row.querySelector('input[name$="[value]"]'));
    });

    // init() выполняется несколько раз на одной странице (DOMContentLoaded + turbo:load),
    // поэтому защищаемся от повторного навешивания обработчиков — иначе один клик
    // добавлял бы две строки.
    var addBtn = document.getElementById("add-variable");
    if (addBtn) {
      function onAddVariable() { container.appendChild(buildRow(nextIndex())); }
      if (addBtn.__baAddVariable) { addBtn.removeEventListener("click", addBtn.__baAddVariable); }
      addBtn.__baAddVariable = onAddVariable;
      addBtn.addEventListener("click", onAddVariable);
    }

    // Удаление строк (делегирование — работает и для изначально отрисованных).
    // Скрытая строка остаётся в форме, а HTML5-валидация не знает про display:none:
    // пустое required-поле имени молча блокировало сабмит («An invalid form control ...
    // is not focusable»). Поэтому при удалении снимаем required. Новая (не сохранённая)
    // строка без id просто убирается из DOM — уничтожать на сервере нечего;
    // сохранённой ставим _destroy=1, чтобы Rails её удалил.
    function onRemoveVariable(e) {
      var btn = e.target.closest(".remove-variable");
      if (!btn) return;
      var row = btn.closest(".variable-row");
      if (!row) return;
      row.querySelectorAll("input[required]").forEach(function (el) { el.required = false; });
      var idInput = row.querySelector('input[name$="[id]"]');
      if (idInput && idInput.value) {
        var hidden = row.querySelector('input[name$="[_destroy]"]');
        if (hidden) { hidden.value = "1"; }
        row.style.display = "none";
      } else {
        row.remove();
      }
    }
    if (container.__baRemoveVar) { container.removeEventListener("click", container.__baRemoveVar); }
    container.__baRemoveVar = onRemoveVariable;
    container.addEventListener("click", onRemoveVariable);
  }

  // Страница «Запуск плея» (runs#new): динамическая подгрузка переменных
  // из выбранного плея (fetch, без перезагрузки), клиентская фильтрация
  // хостов по имени или IP, организации, типу, роли и ОС — применяется строго
  // по кнопке «Применить» (+ «Сбросить») + счётчик выбранных.
  function bindRunForm() {
    var select = document.getElementById("run-play-select");
    var pbSelect = document.getElementById("run-playbook-select");
    if (!select && !pbSelect) return; // не страница запуска

    var container = document.getElementById("run-variables-container");
    var hint = document.getElementById("run-variables-hint");
    var addBtn = document.getElementById("add-variable");
    var list = document.getElementById("run-hosts-list");
    var emptyMsg = document.getElementById("run-hosts-empty");
    var countEl = document.getElementById("run-selected-count");
    var selectAll = document.getElementById("run-select-all");
    var summaryEl = document.getElementById("run-playbook-summary");

    // --- Переменные из плея (fetch при смене выбора) ---
    function buildVariableRow(idx, name, value) {
      var row = document.createElement("div");
      row.className = "variable-row mb-2 row g-2";
      var c1 = document.createElement("div");
      c1.className = "col-md-6";
      var c2 = document.createElement("div");
      c2.className = "col-md-6";
      var nameInput = document.createElement("input");
      nameInput.type = "text";
      nameInput.className = "form-control";
      nameInput.placeholder = "Имя переменной";
      nameInput.name = "variables[" + idx + "][name]";
      nameInput.value = name || "";
      var valueInput = document.createElement("input");
      valueInput.type = "text";
      valueInput.className = "form-control";
      valueInput.placeholder = "Значение";
      valueInput.name = "variables[" + idx + "][value]";
      valueInput.value = (value === null || value === undefined) ? "" : String(value);
      c1.appendChild(nameInput);
      c2.appendChild(valueInput);
      row.appendChild(c1);
      row.appendChild(c2);
      return row;
    }

    function showHint(text) {
      if (!hint) return;
      hint.textContent = text || "Выберите плей или плейбук — список переменных подгрузится.";
      hint.style.display = "";
    }

    // Сводка ветвлений плейбука (бейджи в #run-playbook-summary).
    function clearSummary() {
      if (!summaryEl) return;
      summaryEl.innerHTML = "";
    }

    function renderSummary(sections) {
      if (!summaryEl || !Array.isArray(sections) || sections.length === 0) return;
      var label = document.createElement("label");
      label.className = "form-label mb-1";
      label.textContent = "Ветвления плейбука";
      summaryEl.appendChild(label);
      sections.forEach(function (s) {
        var badge = document.createElement("span");
        badge.className = "badge bg-secondary me-1";
        badge.textContent = s.label + ": " + s.plays;
        summaryEl.appendChild(badge);
      });
    }

    // target: null | { type: "play"|"playbook", id }. Для плея эндпоинт отдаёт
    // массив переменных, для плейбука — объект { variables, sections }.
    function loadVariables(target) {
      container.innerHTML = "";
      clearSummary();
      if (!target || !target.id) { showHint(); return; }
      var param = (target.type === "playbook") ? "playbook_id=" : "play_id=";
      fetch("/run/variables?" + param + encodeURIComponent(target.id), {
        headers: { Accept: "application/json" }
      })
        .then(function (res) {
          return res.json().catch(function () { return {}; }).then(function (data) {
            return { ok: res.ok, data: data };
          });
        })
        .then(function (result) {
          if (!result.ok || result.data === null || result.data === undefined) {
            showHint((result.data && result.data.error) ? result.data.error : "Не удалось загрузить переменные");
            return;
          }
          var data = Array.isArray(result.data) ? { variables: result.data } : result.data;
          if (!Array.isArray(data.variables)) {
            showHint(data.error || "Не удалось загрузить переменные");
            return;
          }
          hint.style.display = "none";
          data.variables.forEach(function (v, i) { container.appendChild(buildVariableRow(i, v.name, v.value)); });
          renderSummary(data.sections);
        })
        .catch(function () { showHint("Не удалось загрузить переменные"); });
    }

    // Селекторы взаимоисключающие: выбор одного очищает другой.
    function onTargetChange(changedEl) {
      var other = (changedEl === select) ? pbSelect : select;
      if (other && other.value !== "") { other.value = ""; }
      loadVariables({ type: (changedEl === select) ? "play" : "playbook", id: changedEl.value });
    }

    if (select && !select.__baRunSelect) {
      select.__baRunSelect = true;
      select.addEventListener("change", function () { onTargetChange(select); });
    }
    if (pbSelect && !pbSelect.__baRunPbSelect) {
      pbSelect.__baRunPbSelect = true;
      pbSelect.addEventListener("change", function () { onTargetChange(pbSelect); });
    }

    // «Добавить переменную» — строка после существующих, нумерация продолжается.
    if (addBtn && !addBtn.__baRunAddVar) {
      addBtn.__baRunAddVar = true;
      addBtn.addEventListener("click", function () {
        container.appendChild(buildVariableRow(container.querySelectorAll(".variable-row").length));
        hint.style.display = "none";
      });
    }

    // --- Фильтрация хостов (клиентская, по data-атрибутам строк) ---
    var hostRows = list ? Array.prototype.slice.call(list.querySelectorAll(".host-run-row")) : [];
    function visibleRows() {
      return hostRows.filter(function (r) { return r.style.display !== "none"; });
    }

    // Поля фильтра хостов (единый поиск + организация/тип/роль/ОС).
    function filterFieldEls() {
      return ["run-filter-q", "run-filter-org", "run-filter-type", "run-filter-role", "run-filter-os"]
        .map(function (id) { return document.getElementById(id); });
    }

    function applyHostFilter() {
      if (!list) return;
      var fields = filterFieldEls();
      if (fields.some(function (el) { return !el; })) return;
      var fQ = fields[0], fOrg = fields[1], fType = fields[2], fRole = fields[3], fOs = fields[4];

      // Как на странице «Хосты»: один текстовый запрос — совпадение по имени или IP.
      var q = fQ.value.trim().toLowerCase();
      var qOrg = fOrg.value;
      var qType = fType.value;
      var qRole = fRole.value;
      var qOs = fOs.value;

      hostRows.forEach(function (row) {
        var ok = true;
        if (q && row.dataset.name.toLowerCase().indexOf(q) === -1 &&
            row.dataset.ip.toLowerCase().indexOf(q) === -1) ok = false;
        if (ok && qOrg && row.dataset.org !== qOrg) ok = false;
        if (ok && qType && row.dataset.type !== qType) ok = false;
        if (ok && qRole && row.dataset.role.split(",").indexOf(qRole) === -1) ok = false;
        if (ok && qOs && row.dataset.os !== qOs) ok = false;
        row.style.display = ok ? "" : "none";
      });

      if (emptyMsg) emptyMsg.style.display = visibleRows().length ? "none" : "";
    }

    function updateSelectedCount() {
      if (!countEl || !list) return;
      var n = list.querySelectorAll("input[name='host_ids[]']:checked").length;
      countEl.textContent = n ? "Выбрано: " + n : "";
    }

    // «Выбрать все видимые»: состояние галочки отражает видимые строки.
    function syncSelectAll() {
      if (!selectAll) return;
      var vis = visibleRows();
      selectAll.checked = vis.length > 0 && vis.every(function (r) {
        var cb = r.querySelector("input[type=checkbox]");
        return cb && cb.checked;
      });
    }

    if (list) {
      // Смена галочек хостов — делегирование на контейнер.
      function onHostCheckChange() { updateSelectedCount(); syncSelectAll(); }
      if (!list.__baRunChecks) {
        list.__baRunChecks = true;
        list.addEventListener("change", onHostCheckChange);
      }

      if (selectAll && !selectAll.__baRunSelectAll) {
        selectAll.__baRunSelectAll = true;
        selectAll.addEventListener("change", function () {
          visibleRows().forEach(function (r) {
            var cb = r.querySelector("input[type=checkbox]");
            if (cb) cb.checked = selectAll.checked;
          });
          updateSelectedCount();
        });
      }

      // Фильтр применяется строго по кнопке «Применить» (без авто-фильтрации при вводе);
      // «Сбросить» очищает все поля и сразу показывает все хосты.
      var applyBtn = document.getElementById("run-filter-apply");
      if (applyBtn && !applyBtn.__baRunFilterApply) {
        applyBtn.__baRunFilterApply = true;
        applyBtn.addEventListener("click", applyHostFilter);
      }
      var resetBtn = document.getElementById("run-filter-reset");
      if (resetBtn && !resetBtn.__baRunFilterReset) {
        resetBtn.__baRunFilterReset = true;
        resetBtn.addEventListener("click", function () {
          filterFieldEls().forEach(function (el) { if (el) el.value = ""; });
          applyHostFilter();
        });
      }

      updateSelectedCount();
    }
  }

  // --- Live-вывод запуска плея (страница /runs/:id) ---
  var outputPollTimer = null;
  function stopOutputPolling() {
    if (outputPollTimer !== null) { clearInterval(outputPollTimer); outputPollTimer = null; }
  }

  function base64ToBytes(b64) {
    var bin = atob(b64);
    var bytes = new Uint8Array(bin.length);
    for (var i = 0; i < bin.length; i++) { bytes[i] = bin.charCodeAt(i); }
    return bytes;
  }

  // Опрашивает /runs/:id/output примерно раз в 700 мс: base64-чанки декодируются
  // стриминговым декодером (мультибайтный UTF-8 не ломается на границе чанков),
  // автоскролл сохраняется, если пользователь у нижнего края, при терминальном
  // статусе поллинг останавливается.
  function bindRunOutputPage() {
    var pre = document.getElementById("run-output");
    if (!pre) return;

    stopOutputPolling();

    var runId = pre.getAttribute("data-run-id");
    var badge = document.getElementById("run-status-badge");
    var exitCodeEl = document.getElementById("run-exit-code-value");
    var offset = 0;
    var decoder = new TextDecoder("utf-8", { stream: true });
    var stopped = false;

    var STATUS_META = {
      pending:   { label: "Ожидает", cls: "bg-secondary" },
      running:   { label: "Выполняется", cls: "bg-primary" },
      succeeded: { label: "Завершён успешно", cls: "bg-success" },
      failed:    { label: "Ошибка", cls: "bg-danger" }
    };

    function isNearBottom() {
      return pre.scrollTop + pre.clientHeight >= pre.scrollHeight - 40;
    }

    function applyStatus(status, exitCode) {
      var meta = STATUS_META[status];
      if (badge && meta) {
        badge.textContent = meta.label;
        badge.className = "badge " + meta.cls;
      }
      if (exitCodeEl && exitCode !== null && exitCode !== undefined) {
        exitCodeEl.textContent = String(exitCode);
      }
    }

    function poll() {
      fetch("/runs/" + runId + "/output?after=" + offset, { headers: { Accept: "application/json" } })
        .then(function (res) { return res.json().catch(function () { return null; }); })
        .then(function (data) {
          if (!data || stopped) return;

          var b64 = data.chunk_b64 || "";
          if (b64.length > 0) {
            var bytes = base64ToBytes(b64);
            offset += bytes.length; // следующий чанк начинается сразу после этого
            var nearBottom = isNearBottom();
            pre.textContent += decoder.decode(bytes, { stream: true });
            if (nearBottom) { pre.scrollTop = pre.scrollHeight; }
          }

          applyStatus(data.status, data.exit_code);

          if (data.status === "succeeded" || data.status === "failed") {
            var tail = decoder.decode(); // сбрасываем буфер стримингового декодера
            if (tail) { pre.textContent += tail; }
            stopped = true;
            stopOutputPolling();
          }
        })
        .catch(function () { /* сетевая ошибка — повторим на следующем тике */ });
    }

    outputPollTimer = setInterval(poll, 700);
    poll();
  }

  // Останавливаем поллинг при уходе со страницы (Turbo-навигация или закрытие вкладки).
  if (!document.__baRunOutputLeaveBound) {
    document.__baRunOutputLeaveBound = true;
    document.addEventListener("turbo:before-visit", stopOutputPolling);
    window.addEventListener("pagehide", stopOutputPolling);
  }

  // Конструктор плейбука: ветвления по ОС и упорядоченные плеи внутри ветвления.
  // Кнопка «Добавить ветвление по ОС» открывает модалку выбора ОС (из «Типов ОС»);
  // подтверждение добавляет блок ветвления из <template> с подставленной выбранной ОС.
  // Плеи — строки с выпадающим списком, отфильтрованным по ОС секции; порядок строк
  // меняется перетаскиванием (HTML5 drag&drop за ручку). Все изменения — в полях формы
  // (без AJAX): сохранённые записи несут явный id и индекс [id], новые получают свободные
  // числовые индексы, значения position пересчитываются 0..n-1 по порядку DOM. Удаление
  // сохранённой записи оставляет в форме только скрытые поля id + _destroy=1.
  function initPlaybookBuilder() {
    var container = document.getElementById("playbook-sections");
    if (!container) return;

    var template = document.getElementById("playbook-section-template");
    var addBtn = document.getElementById("add-os-section-btn");
    var modalEl = document.getElementById("playbook-os-modal");
    var osSelect = document.getElementById("playbook-os-select");
    var confirmBtn = document.getElementById("playbook-os-confirm");

    // Плeи по ОС для выпадающих списков новых строк: {os_type: [[id, имя], ...]}.
    var playsByOs = {};
    try { playsByOs = JSON.parse(container.getAttribute("data-plays-by-os") || "{}"); } catch (err) { playsByOs = {}; }

    // Пересчитать значения position видимых строк ветвления: 0..n-1 в порядке DOM.
    function renumber(scopeEl) {
      var list = scopeEl.classList.contains("section-plays") ? scopeEl : scopeEl.querySelector(".section-plays");
      if (!list) return;
      var i = 0;
      Array.prototype.forEach.call(list.querySelectorAll(".play-row"), function (row) {
        if (row.classList.contains("pb-destroyed")) return;
        var pos = row.querySelector("[data-position-input]");
        if (pos) { pos.value = String(i); }
        i += 1;
      });
    }

    // Следующий свободный числовой индекс ветвления: больше всех занятых
    // (у сохранённых записей — их id, у новых — ранее выданные индексы).
    function nextSectionIndex() {
      var max = -1;
      container.querySelectorAll(".playbook-section[data-name-prefix]").forEach(function (el) {
        var m = el.getAttribute("data-name-prefix").match(/\[(\d+)\]$/);
        if (m) { var n = parseInt(m[1], 10); if (n > max) { max = n; } }
      });
      return max + 1;
    }

    // Следующий свободный числовой индекс строки плея внутри ветвления.
    function nextPlayIndex(sectionEl) {
      var max = -1;
      sectionEl.querySelectorAll(".section-plays [name*='[section_plays_attributes]']").forEach(function (el) {
        var m = el.getAttribute("name").match(/\[section_plays_attributes\]\[(\d+)\]/);
        if (m) { var n = parseInt(m[1], 10); if (n > max) { max = n; } }
      });
      return max + 1;
    }

    // Удалить ветвление/строку плея: для сохранённых записей в форме остаются только
    // скрытые поля id + _destroy=1 (data-pb-keep), видимая часть блока скрывается.
    function destroyBlock(el) {
      var keep = el.querySelectorAll("[data-pb-keep]");
      if (keep.length === 0) { el.remove(); return; }
      Array.prototype.forEach.call(keep, function (input) {
        if (input.getAttribute("name").indexOf("_destroy") !== -1) { input.value = "1"; }
      });
      Array.prototype.slice.call(el.children).forEach(function (child) {
        if (!child.hasAttribute("data-pb-keep")) { child.remove(); }
      });
      el.classList.add("pb-destroyed");
      el.style.display = "none";
    }

    function makeBtn(cls, icon, title) {
      var b = document.createElement("button");
      b.type = "button";
      b.className = "btn btn-sm " + cls;
      b.title = title;
      b.innerHTML = '<i class="bi ' + icon + '"></i>';
      return b;
    }

    // Строка плея в ветвлении: ручка перетаскивания, выпадающий список, отфильтрованный
    // по ОС секции, скрытое position и кнопка удаления. Индекс явный (см. nextPlayIndex).
    function addPlayRow(sectionEl) {
      var os = sectionEl.getAttribute("data-os");
      var prefix = sectionEl.getAttribute("data-name-prefix") + "[section_plays_attributes][" + nextPlayIndex(sectionEl) + "]";

      var row = document.createElement("div");
      row.className = "d-flex align-items-center gap-2 mb-1 play-row";

      var handle = document.createElement("span");
      handle.className = "play-drag-handle text-secondary";
      handle.title = "Перетащите, чтобы изменить порядок";
      handle.innerHTML = '<i class="bi bi-grip-vertical"></i>';

      var select = document.createElement("select");
      select.className = "form-select form-select-sm flex-grow-1 play-select";
      select.name = prefix + "[play_id]";
      var blank = document.createElement("option");
      blank.value = "";
      blank.textContent = "\u2014 выберите плей \u2014";
      select.appendChild(blank);
      (playsByOs[os] || []).forEach(function (p) {
        var opt = document.createElement("option");
        opt.value = String(p[0]);
        opt.textContent = p[1];
        select.appendChild(opt);
      });

      var posInput = document.createElement("input");
      posInput.type = "hidden";
      posInput.name = prefix + "[position]";
      posInput.value = "0"; // renumber() сразу поправит
      posInput.setAttribute("data-position-input", "");

      var removeBtn = makeBtn("btn-outline-danger", "bi-x-lg", "Убрать плей из ветвления");
      removeBtn.classList.add("play-remove-btn");

      row.appendChild(handle);
      row.appendChild(select);
      row.appendChild(posInput);
      row.appendChild(removeBtn);

      sectionEl.querySelector(".section-plays").appendChild(row);
      renumber(sectionEl);
    }

    // --- Модалка выбора ОС: новое ветвление или смена ОС у существующего. ---
    var osModal = null;
    var pendingSectionEl = null; // секция, у которой меняем ОС; null — создаём новое ветвление

    function openOsModal(sectionEl) {
      if (!modalEl || !osSelect || typeof bootstrap === "undefined") return;
      pendingSectionEl = sectionEl || null;
      var title = document.getElementById("playbook-os-modal-title");
      if (title) { title.textContent = sectionEl ? "Изменить ОС ветвления" : "Добавить ветвление по ОС"; }
      osSelect.value = sectionEl ? (sectionEl.getAttribute("data-os") || "") : "";
      // ОС, занятые другими живыми ветвлениями, выбрать нельзя.
      var taken = {};
      container.querySelectorAll(".playbook-section").forEach(function (s) {
        if (s !== sectionEl && !s.classList.contains("pb-destroyed")) { taken[s.getAttribute("data-os")] = true; }
      });
      Array.prototype.forEach.call(osSelect.options, function (opt) { opt.disabled = !!taken[opt.value]; });
      if (!osModal) { osModal = new bootstrap.Modal(modalEl); }
      osModal.show();
    }

    function onConfirmOs() {
      var os = osSelect.value;
      if (!os) { osSelect.focus(); return; }
      var label = osSelect.options[osSelect.selectedIndex] ? osSelect.options[osSelect.selectedIndex].text : os;
      if (pendingSectionEl) { setSectionOs(pendingSectionEl, os, label); } else { createSection(os, label); }
      pendingSectionEl = null;
      if (osModal) { osModal.hide(); }
    }

    function setSectionOs(sectionEl, os, label) {
      if (sectionEl.getAttribute("data-os") === os) return; // та же ОС — ничего не сбрасываем

      // Смена ОС: список плеев ветвления сбрасывается. Сохранённые строки остаются в форме
      // как скрытые id + _destroy=1 (destroyBlock), новые — просто удаляются из DOM.
      Array.prototype.forEach.call(
        sectionEl.querySelectorAll(".play-row:not(.pb-destroyed)"),
        function (row) { destroyBlock(row); }
      );

      sectionEl.setAttribute("data-os", os);
      var labelEl = sectionEl.querySelector("[data-os-label]");
      if (labelEl) { labelEl.textContent = label; }
      var input = sectionEl.querySelector("[data-os-type-input]");
      if (input) { input.value = os; }
      renumber(sectionEl);
    }

    // Ветвление из шаблона: подставляем свободный индекс в имена полей и выбранную ОС.
    function createSection(os, label) {
      if (!template) return;
      var idx = nextSectionIndex();
      container.appendChild(document.importNode(template.content, true));
      var sectionEl = container.lastElementChild;
      sectionEl.setAttribute("data-name-prefix", "playbook[sections_attributes][" + idx + "]");
      Array.prototype.forEach.call(sectionEl.querySelectorAll("[name]"), function (el) {
        el.name = el.getAttribute("name").replace("__IDX__", String(idx));
      });
      setSectionOs(sectionEl, os, label);
    }

    // init() выполняется несколько раз (DOMContentLoaded + turbo:load/render) —
    // защищаемся от дублирования обработчиков на одном и том же DOM.
    if (!container.__pbBound) {
      container.__pbBound = true;

      // Кнопки внутри ветвлений (делегирование: новые блоки появляются динамически).
      container.addEventListener("click", function (e) {
        var btn = e.target.closest ? e.target.closest("button") : null;
        if (!btn || !container.contains(btn)) return;

        if (btn.classList.contains("section-remove-btn")) {
          destroyBlock(btn.closest(".playbook-section"));
        } else if (btn.classList.contains("change-os-btn")) {
          openOsModal(btn.closest(".playbook-section"));
        } else if (btn.classList.contains("add-play-btn")) {
          addPlayRow(btn.closest(".playbook-section"));
        } else if (btn.classList.contains("play-remove-btn")) {
          var list = btn.closest(".section-plays");
          destroyBlock(btn.closest(".play-row"));
          renumber(list);
        }
      });

      // Порядок плеев внутри ветвления: HTML5 drag&drop. draggable включается только
      // при захвате за ручку — иначе select в строке не работал бы нормально.
      var draggedRow = null;

      function clearDropMarks() {
        container.querySelectorAll(".pb-drop-before, .pb-drop-after").forEach(function (el) {
          el.classList.remove("pb-drop-before", "pb-drop-after");
        });
      }

      function finishDrag() {
        if (!draggedRow) return;
        draggedRow.removeAttribute("draggable");
        draggedRow.classList.remove("opacity-50");
        var sectionEl = draggedRow.closest(".playbook-section");
        if (sectionEl) { renumber(sectionEl); }
        draggedRow = null;
        clearDropMarks();
      }

      container.addEventListener("mousedown", function (e) {
        var handle = e.target.closest ? e.target.closest(".play-drag-handle") : null;
        if (!handle) return;
        var row = handle.closest(".play-row");
        if (row && !row.classList.contains("pb-destroyed")) { row.setAttribute("draggable", "true"); }
      });

      container.addEventListener("dragstart", function (e) {
        var row = e.target && e.target.closest ? e.target.closest(".play-row") : null;
        if (!row || row.getAttribute("draggable") !== "true" || row.classList.contains("pb-destroyed")) return;
        draggedRow = row;
        row.classList.add("opacity-50");
        if (e.dataTransfer) {
          e.dataTransfer.effectAllowed = "move";
          try { e.dataTransfer.setData("text/plain", ""); } catch (err) { /* IE — не поддерживаем */ }
        }
      });

      container.addEventListener("dragover", function (e) {
        if (!draggedRow) return;
        var row = e.target && e.target.closest ? e.target.closest(".play-row") : null;
        if (!row || row === draggedRow || row.classList.contains("pb-destroyed")) return;
        e.preventDefault(); // разрешить drop
        if (e.dataTransfer) { e.dataTransfer.dropEffect = "move"; }
        clearDropMarks();
        var rect = row.getBoundingClientRect();
        row.classList.add((e.clientY - rect.top) < rect.height / 2 ? "pb-drop-before" : "pb-drop-after");
      });

      container.addEventListener("drop", function (e) {
        if (!draggedRow) return;
        e.preventDefault();
        var row = e.target && e.target.closest ? e.target.closest(".play-row") : null;
        if (row && row !== draggedRow && !row.classList.contains("pb-destroyed")) {
          var rect = row.getBoundingClientRect();
          var before = (e.clientY - rect.top) < rect.height / 2;
          row.parentElement.insertBefore(draggedRow, before ? row : row.nextSibling);
        }
        finishDrag();
      });

      container.addEventListener("dragend", function () { finishDrag(); });
    }

    // Кнопка «Добавить ветвление по ОС» — открывает модалку выбора ОС.
    if (addBtn && !addBtn.__pbAdd) {
      addBtn.__pbAdd = true;
      addBtn.addEventListener("click", function () { openOsModal(null); });
    }
    if (confirmBtn && !confirmBtn.__pbConfirm) {
      confirmBtn.__pbConfirm = true;
      confirmBtn.addEventListener("click", onConfirmOs);
    }

    // Начальная нумерация позиций для серверно-отрендеренных ветвлений.
    container.querySelectorAll(".playbook-section").forEach(renumber);
  }

  function init() {
    initTheme();
    initSidebar();
    initSubmenu();
    initSelectAll();
    bindModalButtons();
    initDeleteSelected();
    bindEditVariables();
    bindRunForm();
    bindRunOutputPage();
    initPlaybookBuilder();
  }
  onTurboLoad(init);
  window.WebAnsible = { openForm: openForm, showModal: showModal };
})();
