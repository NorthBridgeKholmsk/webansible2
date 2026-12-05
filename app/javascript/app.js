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
        applyPlayEditorTheme(); // перекрасить CodeMirror без перезагрузки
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
    // Аккордеон: одновременно раскрыта максимум одна группа.
    var groups = Array.prototype.slice.call(document.querySelectorAll(".nav-group"));
    var openKey = "webansible-group-open";
    function setOpen(group) {
      groups.forEach(function (g) { g.classList.toggle("open", g === group); });
      if (group) { localStorage.setItem(openKey, group.getAttribute("data-group") || ""); }
      else { localStorage.removeItem(openKey); }
    }
    // Начальное состояние: группа с активной ссылкой в приоритете, иначе — последняя раскрытая из хранилища.
    var initial = null;
    groups.forEach(function (g) { if (!initial && g.querySelector(".nav-link.active")) { initial = g; } });
    if (!initial) {
      var saved = localStorage.getItem(openKey);
      groups.forEach(function (g) {
        if (!initial && saved && g.getAttribute("data-group") === saved) { initial = g; }
      });
    }
    // Чистим устаревшие погрупповые ключи.
    groups.forEach(function (g) { localStorage.removeItem("webansible-group-" + (g.getAttribute("data-group") || "x")); });
    if (initial) { setOpen(initial); } else { localStorage.removeItem(openKey); }
    groups.forEach(function (group) {
      var title = group.querySelector(".nav-group-title");
      if (!title) return;
      function open(e) {
        e.preventDefault();
        // Клик по раскрытой группе сворачивает её — тогда ничего не раскрыто.
        setOpen(group.classList.contains("open") ? null : group);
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
    var step1Error = document.getElementById("run-step1-error");

    // --- Навигация мастера: три шага, кнопки «Назад»/«Далее» внизу.
    // Все поля всех шагов остаются в одной форме (скрытые панели тоже сабмитятся),
    // поэтому переключение шагов ничего не теряет; на последнем — сабмит по «Запуск».
    var stepEls = [1, 2, 3].map(function (n) { return document.getElementById("run-step-" + n); });
    var badgeEls = Array.prototype.slice.call(document.querySelectorAll("[data-step-badge]"));
    var prevBtn = document.getElementById("run-prev");
    var nextBtn = document.getElementById("run-next");
    var submitBtn = document.getElementById("run-submit");
    var wizardEl = document.getElementById("run-wizard");
    var currentStep = 1;

    function showStep(n) {
      currentStep = n;
      stepEls.forEach(function (el, i) { if (el) el.classList.toggle("d-none", i + 1 !== n); });
      badgeEls.forEach(function (b) {
        var active = Number(b.dataset.stepBadge) === n;
        b.classList.toggle("text-bg-primary", active);
        b.classList.toggle("text-bg-light", !active);
      });
      if (prevBtn) prevBtn.classList.toggle("d-none", n === 1);
      if (nextBtn) nextBtn.classList.toggle("d-none", n === 3);
      if (submitBtn) submitBtn.classList.toggle("d-none", n !== 3);
    }

    // Валидация шага 1 перед «Далее»: объект выбран, для плейбука — ≥1 отмеченный плей.
    function step1Valid() {
      var hasTarget = (select && select.value) || (pbSelect && pbSelect.value);
      if (!hasTarget) return "Выберите плей или плейбук.";
      if (pbSelect && pbSelect.value) {
        var checked = document.querySelectorAll("#run-plays-container .run-play-checkbox:checked").length;
        if (!checked) return "Отметьте хотя бы один плей плейбука.";
      }
      return null;
    }

    function showStep1Error(msg) {
      if (!step1Error) return;
      step1Error.textContent = msg || "";
      step1Error.classList.toggle("d-none", !msg);
    }

    // При ошибке сервера (422) сразу открываем шаг, к которому относится ошибка.
    var initialStep = 1;
    if (wizardEl && wizardEl.dataset.errorStep) {
      var s = parseInt(wizardEl.dataset.errorStep, 10);
      if (!isNaN(s)) initialStep = Math.min(3, Math.max(1, s));
    }
    showStep(initialStep);

    if (nextBtn && !nextBtn.__baRunNext) {
      nextBtn.__baRunNext = true;
      nextBtn.addEventListener("click", function () {
        if (currentStep === 1) {
          var err = step1Valid();
          showStep1Error(err);
          if (err) return;
        }
        showStep(currentStep + 1);
      });
    }
    if (prevBtn && !prevBtn.__baRunPrev) {
      prevBtn.__baRunPrev = true;
      prevBtn.addEventListener("click", function () { showStep(Math.max(1, currentStep - 1)); });
    }

    // --- Переменные из плея (fetch при смене выбора) ---
    // Структурное значение переменной (список/объект из vars: плея)?
    function isStructuredValue(value) {
      return Array.isArray(value) || (value !== null && typeof value === "object");
    }

    // Читаемый предпросмотр структуры для поля формы: список скаляров — "a, b",
    // сложное (вложенные списки/объекты) — компактный JSON.
    function variablePreview(value) {
      if (Array.isArray(value)) {
        var scalars = value.every(function (v) { return typeof v === "string" || typeof v === "number"; });
        return scalars ? value.join(", ") : JSON.stringify(value);
      }
      return JSON.stringify(value);
    }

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
      if (isStructuredValue(value)) {
        // Структура: показываем read-only предпросмотр, а саму структуру несём в
        // скрытом поле raw_value (JSON) — сервер декодирует её в настоящий список.
        valueInput.value = variablePreview(value);
        valueInput.readOnly = true;
        var rawInput = document.createElement("input");
        rawInput.type = "hidden";
        rawInput.name = "variables[" + idx + "][raw_value]";
        rawInput.value = JSON.stringify(value);
        c2.appendChild(valueInput);
        c2.appendChild(rawInput);
      } else {
        valueInput.value = (value === null || value === undefined) ? "" : String(value);
        c2.appendChild(valueInput);
      }
      c1.appendChild(nameInput);
      row.appendChild(c1);
      row.appendChild(c2);
      return row;
    }

    function showHint(text) {
      if (!hint) return;
      hint.textContent = text || "Выберите плей или плейбук — список переменных подгрузится.";
      hint.style.display = "";
    }

    // Чеклист плеев плейбука в #run-playbook-summary. Снятие галки = исключить
    // плей из запуска; скрытое sentinel-поле отличает «сняты все» от «нет чеклиста».
    function clearPlaysChecklist() {
      if (!summaryEl) return;
      summaryEl.innerHTML = "";
    }

    function renderPlaysChecklist(sections) {
      if (!summaryEl || !Array.isArray(sections) || sections.length === 0) return;
      var label = document.createElement("label");
      label.className = "form-label mb-1";
      label.textContent = "Плеи плейбука (снимите галку, чтобы исключить из запуска)";
      summaryEl.appendChild(label);

      var box = document.createElement("div");
      box.id = "run-plays-container";
      var sentinel = document.createElement("input");
      sentinel.type = "hidden";
      sentinel.name = "included_section_play_ids[]";
      sentinel.value = "";
      box.appendChild(sentinel);

      sections.forEach(function (s) {
        if (!Array.isArray(s.items) || s.items.length === 0) return;
        var group = document.createElement("div");
        group.className = "mb-2";
        var gtitle = document.createElement("div");
        gtitle.className = "fw-semibold small text-muted mb-1";
        gtitle.textContent = s.label;
        group.appendChild(gtitle);
        var inner = document.createElement("div");
        inner.className = "border rounded p-2";
        inner.style.maxHeight = "200px";
        inner.style.overflowY = "auto";
        s.items.forEach(function (item) {
          var wrap = document.createElement("div");
          wrap.className = "form-check";
          var cb = document.createElement("input");
          cb.type = "checkbox";
          cb.checked = true;
          cb.value = String(item.id);
          cb.name = "included_section_play_ids[]";
          cb.id = "run-sp-" + item.id;
          cb.className = "form-check-input run-play-checkbox";
          var lab = document.createElement("label");
          lab.htmlFor = cb.id;
          lab.className = "form-check-label mb-0";
          lab.textContent = item.name || ("плей #" + item.id);
          wrap.appendChild(cb);
          wrap.appendChild(lab);
          inner.appendChild(wrap);
        });
        group.appendChild(inner);
        box.appendChild(group);
      });
      summaryEl.appendChild(box);
    }

    // Сколько строк переменных пришло с сервера; остальные — добавленные вручную.
    var parsedRowCount = 0;

    function reindexRow(row, idx) {
      Array.prototype.forEach.call(row.querySelectorAll("[name]"), function (el) {
        el.name = el.name.replace(/\[\d+\]/, "[" + idx + "]");
      });
    }

    // Пересобираем строки переменных по новому списку, сохраняя пользовательские.
    function rebuildVariableRows(variables) {
      if (!container) return;
      var rows = Array.prototype.slice.call(container.querySelectorAll(".variable-row"));
      var userRows = rows.slice(parsedRowCount);
      container.innerHTML = "";
      variables.forEach(function (v, i) { container.appendChild(buildVariableRow(i, v.name, v.value)); });
      userRows.forEach(function (row, k) {
        reindexRow(row, variables.length + k);
        container.appendChild(row);
      });
      parsedRowCount = variables.length;
    }

    // Текущий выбор галок чеклиста (массив id) или null, если чеклиста нет.
    function currentIncludedIds() {
      var box = document.getElementById("run-plays-container");
      if (!box) return null;
      var ids = [];
      Array.prototype.forEach.call(box.querySelectorAll(".run-play-checkbox:checked"), function (cb) {
        ids.push(cb.value);
      });
      return ids;
    }

    // Глубокая ссылка ?playbook_id=N: сервер уже отрисовал чеклист и строки
    // переменных — считаем их распарсенными, чтобы toggle не дублировал.
    if (pbSelect && pbSelect.value && container) {
      parsedRowCount = container.querySelectorAll(".variable-row").length;
    }

    // Загрузка переменных плея (эндпоинт отдаёт массив). Чеклист не нужен.
    function loadPlayVariables(playId) {
      clearPlaysChecklist();
      parsedRowCount = 0;
      if (!container) return;
      container.innerHTML = "";
      if (!playId) { showHint(); return; }
      fetch("/run/variables?play_id=" + encodeURIComponent(playId), { headers: { Accept: "application/json" } })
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
          rebuildVariableRows(data.variables);
        })
        .catch(function () { showHint("Не удалось загрузить переменные"); });
    }

    // Переменные плейбука по включённым плеям. includedIds: null → все (выбор),
    // массив → текущий выбор галок (toggle). renderChecklist — пересобрать чеклист.
    function fetchPbVariables(playbookId, includedIds, renderChecklist) {
      var url = "/run/variables?playbook_id=" + encodeURIComponent(playbookId);
      if (Array.isArray(includedIds)) {
        url += "&" + includedIds.map(function (id) {
          return "included_section_play_ids[]=" + encodeURIComponent(id);
        }).join("&");
      }
      fetch(url, { headers: { Accept: "application/json" } })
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
          if (renderChecklist && Array.isArray(data.sections)) renderPlaysChecklist(data.sections);
          rebuildVariableRows(data.variables);
        })
        .catch(function () { showHint("Не удалось загрузить переменные"); });
    }

    // Селекторы взаимоисключающие: выбор одного очищает другой.
    function onTargetChange(changedEl) {
      var other = (changedEl === select) ? pbSelect : select;
      if (other && other.value !== "") { other.value = ""; }
      showStep1Error(null); // объект выбран — сбрасываем ошибку валидации шага 1
      if (changedEl === select) {
        loadPlayVariables(select.value);
      } else {
        parsedRowCount = 0;
        if (container) container.innerHTML = "";
        fetchPbVariables(pbSelect.value, null, true); // все плеи включены
      }
    }

    // Смена галки чеклиста: пересчитываем переменные только по включённым плеям.
    if (summaryEl && !summaryEl.__baRunPlays) {
      summaryEl.__baRunPlays = true;
      summaryEl.addEventListener("change", function (e) {
        var t = e.target;
        if (!t || !t.classList || !t.classList.contains("run-play-checkbox")) return;
        if (!pbSelect || !pbSelect.value) return;
        if (t.checked) showStep1Error(null); // плей отмечен — сбрасываем ошибку шага 1
        fetchPbVariables(pbSelect.value, currentIncludedIds(), false);
      });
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
      syncSelectAll(); // отразить восстановленный выбор хостов (после 422) в «выбрать все видимые»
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

    // «Прервать»: подтверждение перед POST (задачи, уже идущие на хостах, могут
    // остановиться некорректно — ansible не умеет откат). .submit() повторно
    // submit-событие не вызывает.
    var cancelForm = document.getElementById("run-cancel-form");
    if (cancelForm && !cancelForm.__baCancelBound) {
      cancelForm.__baCancelBound = true;
      cancelForm.addEventListener("submit", function (e) {
        e.preventDefault();
        if (!confirm("Прервать запуск? Задачи, уже выполняющиеся на хостах, могут остановиться некорректно.")) return;
        cancelForm.submit();
      });
    }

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
      failed:    { label: "Ошибка", cls: "bg-danger" },
      cancelled: { label: "Прерван", cls: "bg-warning text-dark" }
    };

    // Терминальные статусы: при них поллинг останавливается (как на сервере —
    // Run::TERMINAL_STATUSES).
    var TERMINAL_RUN_STATUSES = ["succeeded", "failed", "cancelled"];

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

          if (TERMINAL_RUN_STATUSES.indexOf(data.status) !== -1) {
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

  // ===== Дерево списков плеев/плейбуков: drag&drop записей между группами =====
  // Обработчики делегированы на document, поэтому переживают turbo-stream-замену
  // контейнера дерева (после каждого перенода DOM пересоздаётся).
  var treeDndBound = false;
  function bindTreeDnd() {
    if (treeDndBound) return;
    treeDndBound = true;

    function clearMarks() {
      document.querySelectorAll(".ba-drop-hover").forEach(function (el) { el.classList.remove("ba-drop-hover"); });
    }

    // Дерево и узел-группа под курсором: {tree, node} — node может быть null
    // (сброс в «без группы»). Вне дерева возвращает null.
    function treeTarget(target) {
      if (!target || !target.closest) return null;
      var tree = target.closest(".ba-tree");
      if (!tree) return null;
      return { tree: tree, node: target.closest(".ba-tree-node") };
    }

    // Автоскролл дерева во время перетаскивания. Браузер сам не скроллит вложенные
    // контейнеры при HTML5 DnD, поэтому у краёв .ba-tree прокручиваем его вручную:
    // пока последняя точка указателя в «горячей» зоне (HOT px от края) — двигаем
    // scrollTop, скорость растёт к краю. Тикаем интервалом, а не по dragover: при
    // неподвижном курсоре drag-события не приходят, и список должен продолжать
    // скроллиться, пока нужная группа не окажется под указателем.
    var HOT = 48;
    var dragTree = null;      // дерево, в котором идёт перенос
    var lastDragOver = null;  // последние координаты указателя ({x, y})
    var autoScrollTimer = null;

    function autoScrollTick() {
      if (!window.__treeDragId || !dragTree || !lastDragOver || !dragTree.isConnected) return;
      var r = dragTree.getBoundingClientRect();
      // Указатель за пределами дерева (с запасом на горячую зону) — не скроллим.
      if (lastDragOver.x < r.left - HOT || lastDragOver.x > r.right + HOT ||
          lastDragOver.y < r.top - HOT || lastDragOver.y > r.bottom + HOT) return;
      var step = 0;
      if (lastDragOver.y < r.top + HOT) {
        step = -(6 + 30 * (1 - Math.max(0, lastDragOver.y - r.top) / HOT));
      } else if (lastDragOver.y > r.bottom - HOT) {
        step = 6 + 30 * (1 - Math.max(0, r.bottom - lastDragOver.y) / HOT);
      }
      if (step !== 0) { dragTree.scrollTop += step; }
    }

    function startAutoScroll() {
      if (!autoScrollTimer) { autoScrollTimer = setInterval(autoScrollTick, 30); }
    }

    function stopAutoScroll() {
      if (autoScrollTimer) { clearInterval(autoScrollTimer); autoScrollTimer = null; }
      dragTree = null;
      lastDragOver = null;
    }

    document.addEventListener("dragstart", function (e) {
      var row = e.target && e.target.closest ? e.target.closest(".ba-record-row[draggable]") : null;
      if (!row || !row.closest(".ba-tree")) return;
      window.__treeDragId = row.dataset.recordId;
      dragTree = row.closest(".ba-tree");
      startAutoScroll();
      if (e.dataTransfer) {
        e.dataTransfer.effectAllowed = "move";
        try { e.dataTransfer.setData("text/plain", row.dataset.recordId); } catch (_) {}
      }
      // Класс ставим с задержкой, чтобы браузер успел снять «снимок» строки.
      setTimeout(function () { row.classList.add("ba-dragging"); }, 0);
    });

    document.addEventListener("dragend", function (e) {
      var row = e.target && e.target.closest ? e.target.closest(".ba-record-row") : null;
      if (row) row.classList.remove("ba-dragging");
      clearMarks();
      stopAutoScroll();
      window.__treeDragId = null;
    });

    document.addEventListener("dragover", function (e) {
      if (!window.__treeDragId) return;
      lastDragOver = { x: e.clientX, y: e.clientY }; // для автоскролла у краёв дерева
      var t = treeTarget(e.target);
      if (!t) return;
      e.preventDefault(); // разрешить drop
      if (e.dataTransfer) { e.dataTransfer.dropEffect = "move"; }
      clearMarks();
      if (t.node) {
        t.node.querySelector(":scope > .ba-group-row").classList.add("ba-drop-hover");
      } else {
        t.tree.classList.add("ba-drop-hover");
      }
    });

    document.addEventListener("drop", function (e) {
      if (!window.__treeDragId) return;
      var t = treeTarget(e.target);
      if (!t) return;
      e.preventDefault();
      stopAutoScroll();
      moveTreeRecord(t.tree, window.__treeDragId, t.node ? t.node.dataset.groupId : "");
    });

    // PATCH move_group → turbo-stream replace контейнера дерева.
    function moveTreeRecord(tree, recordId, groupId) {
      var id = window.__treeDragId;
      window.__treeDragId = null;
      clearMarks();
      var kind;
      if (tree.classList.contains("ba-tree--file")) { kind = "files"; }
      else if (tree.classList.contains("ba-tree--playbook")) { kind = "playbooks"; }
      else { kind = "plays"; }
      var tokenEl = document.querySelector('meta[name="csrf-token"]');
      var fd = new FormData();
      fd.append("project_group_id", groupId || "");
      fetch(kind + "/" + recordId + "/move_group", {
        method: "PATCH",
        body: fd,
        credentials: "same-origin",
        headers: tokenEl ? { "X-CSRF-Token": tokenEl.content } : {}
      }).then(function (r) {
        if (!r.ok) throw new Error("move_group failed: " + r.status);
        return r.text();
      }).then(function (html) {
        var doc = new DOMParser().parseFromString(html, "text/html");
        doc.querySelectorAll('turbo-stream[action="replace"]').forEach(function (s) {
          var el = document.getElementById(s.getAttribute("target"));
          var tpl = s.querySelector("template");
          if (el && tpl) { el.outerHTML = tpl.innerHTML; }
        });
      }).catch(function () {
        window.location.reload(); // при ошибке — обычная перезагрузка списка
      });
    }
  }

  // ===== Дерево списков: сворачивание узлов групп и инлайн-форм =====
  // Триггеры несут data-ba-collapse="#target". Переключаем .show сами, а не через
  // bootstrap.bundle.js: если бандл по какой-то причине не загрузился/не отработал
  // (кэш, блокировщик), дерево всё равно сворачивается. Делегирование на document —
  // переживает turbo-stream-замену дерева.
  var treeCollapseBound = false;
  function bindTreeCollapse() {
    if (treeCollapseBound) return;
    treeCollapseBound = true;

    document.addEventListener("click", function (e) {
      var trigger = e.target && e.target.closest ? e.target.closest("[data-ba-collapse]") : null;
      if (!trigger) return;
      var targetEl = document.querySelector(trigger.getAttribute("data-ba-collapse"));
      if (!targetEl) return;
      var show = !targetEl.classList.contains("show");
      targetEl.classList.toggle("show", show);
      trigger.classList.toggle("collapsed", !show);
      if (trigger.hasAttribute("aria-expanded")) {
        trigger.setAttribute("aria-expanded", show ? "true" : "false");
      }
    });
  }

  // ===== Диалог загрузки файла: автозаполнение «Имя в списке» из выбранного файла =====
  // Модальное окно живёт на странице списка файлов; после drag&drop заменяется
  // только #files-tree-wrap, поэтому простая привязка к id переживает turbo-stream.
  function bindFileUploadName() {
    var input = document.getElementById("file-upload-input");
    if (!input || input.dataset.baBound) return;
    input.dataset.baBound = "1";
    input.addEventListener("change", function () {
      var nameEl = document.getElementById("file-display-name");
      if (nameEl && input.files.length > 0) { nameEl.value = input.files[0].name; }
    });
  }

  // ===== Форма плея: вставка пути к файлу из модалки в textarea «Содержимое» =====
  // Пункт списка несёт data-file-path, целевой textarea задаётся атрибутом
  // data-insert-into на .modal. Делегирование на document — переживает замену DOM.
  // ===== Форма плея: редактор YAML (CodeMirror) для textarea «Содержимое» =====
  // Оригинальный textarea остаётся в DOM (скрыт, имя play[content] сохранено),
  // поэтому обычная отправка формы работает без изменений; инстанс CodeMirror
  // кладём на элемент (__baCm), чтобы вставка пути к файлу шла через редактор.
  var playEditors = []; // инстансы CodeMirror плея (редактор и read-only просмотр)
  function playEditorTheme() {
    return document.documentElement.getAttribute("data-theme") === "dark" ? "material-darker" : "default";
  }
  function initPlayContentEditor() {
    var ta = document.getElementById("play_content");
    if (!ta || ta.dataset.baCm) return;
    if (typeof CodeMirror === "undefined") return; // деградация до обычного textarea
    ta.dataset.baCm = "1";
    var wrap = document.createElement("div");
    ta.parentNode.insertBefore(wrap, ta);
    ta.style.display = "none";
    var cm = CodeMirror(wrap, {
      value: ta.value,
      mode: "yaml",
      lineNumbers: true,
      indentUnit: 2,
      tabSize: 2,
      theme: playEditorTheme()
    });
    ta.__baCm = cm; // чтобы вставка пути к файлу шла через редактор
    cm.on("change", function () { ta.value = cm.getValue(); });
    playEditors.push(cm);
  }
  // Страница просмотра плея: read-only подсветка содержимого из <pre>.
  function initPlayContentView() {
    var el = document.getElementById("play_content_view");
    if (!el || el.dataset.baCm) return;
    if (typeof CodeMirror === "undefined") return; // деградация до обычного <pre>
    el.dataset.baCm = "1";
    var wrap = document.createElement("div");
    el.parentNode.insertBefore(wrap, el);
    el.style.display = "none";
    playEditors.push(CodeMirror(wrap, {
      value: el.textContent,
      mode: "yaml",
      lineNumbers: true,
      lineWrapping: true,
      readOnly: true,
      theme: playEditorTheme()
    }));
  }
  // Переключение темы «на лету» — перекрашиваем редакторы без перезагрузки.
  function applyPlayEditorTheme() {
    playEditors.forEach(function (cm) { cm.setOption("theme", playEditorTheme()); });
  }

  var filePickerInsertBound = false;
  function bindFilePickerInsert() {
    if (filePickerInsertBound) return;
    filePickerInsertBound = true;
    document.addEventListener("click", function (e) {
      var item = e.target && e.target.closest ? e.target.closest("[data-file-path]") : null;
      if (!item) return;
      var modalEl = item.closest(".modal");
      var taId = modalEl && modalEl.getAttribute("data-insert-into");
      var ta = taId && document.getElementById(taId);
      if (!ta) return;
      var text = item.getAttribute("data-file-path") || "";
      var cm = ta.__baCm; // инстанс CodeMirror, если редактор инициализирован
      if (cm) {
        cm.replaceRange(text, cm.getCursor("start"), cm.getCursor("end"));
        cm.focus();
      } else {
        var start = typeof ta.selectionStart === "number" ? ta.selectionStart : ta.value.length;
        var end = typeof ta.selectionEnd === "number" ? ta.selectionEnd : start;
        ta.value = ta.value.slice(0, start) + text + ta.value.slice(end);
        ta.selectionStart = ta.selectionEnd = start + text.length;
        ta.focus();
      }
      if (modalEl && typeof bootstrap !== "undefined") {
        var modal = bootstrap.Modal.getInstance(modalEl);
        if (modal) modal.hide();
      }
    });
  }

  // «Доступ к API» на страницах пользователя: показ/скрытие блока ключа,
  // генерация через POST (JSON) и модалка с ключом (показывается один раз).
  var apiKeyHandlerBound = false;
  function initApiKeyForm() {
    // Синхронизация видимости #api-key-block со свитчем (элементы есть только на страницах пользователей).
    var apiSwitch = document.getElementById("user_api_enabled");
    if (apiSwitch && !apiSwitch.__baApiSynced) {
      apiSwitch.__baApiSynced = true;
      var keyBlock = document.getElementById("api-key-block");
      function syncApiKeyBlock() {
        if (keyBlock) keyBlock.style.display = apiSwitch.checked ? "" : "none";
      }
      apiSwitch.addEventListener("change", syncApiKeyBlock);
      syncApiKeyBlock();
    }

    // Генерация и копирование — один document-level listener (переживает переходы Turbo).
    if (apiKeyHandlerBound) return;
    apiKeyHandlerBound = true;
    document.addEventListener("click", function (e) {
      var genBtn = e.target && e.target.closest ? e.target.closest("[data-api-key-generate]") : null;
      if (genBtn) { generateApiKey(genBtn); return; }
      if (e.target && e.target.closest && e.target.closest("#api-key-copy")) copyApiKey();
    });
  }

  function generateApiKey(btn) {
    var url = btn.getAttribute("data-api-key-generate");
    var tokenEl = document.querySelector('meta[name="csrf-token"]');
    btn.disabled = true;
    fetch(url, {
      method: "POST",
      headers: {
        "X-CSRF-Token": tokenEl ? tokenEl.content : "",
        "Accept": "application/json"
      }
    })
      .then(function (res) {
        return res.json().catch(function () { return {}; }).then(function (data) {
          return { ok: res.ok, data: data };
        });
      })
      .then(function (result) {
        if (!result.ok || !result.data.api_key) {
          alert(result.data.error || "Не удалось сгенерировать API-ключ");
          btn.disabled = false;
          return;
        }
        var input = document.getElementById("api-key-value");
        if (input) input.value = result.data.api_key;
        var modalEl = document.getElementById("api-key-modal");
        if (modalEl && typeof bootstrap !== "undefined") {
          var modal = bootstrap.Modal.getInstance(modalEl) || new bootstrap.Modal(modalEl);
          modal.show();
        }
      })
      .catch(function () {
        alert("Ошибка сети при генерации API-ключа");
        btn.disabled = false;
      });
  }

  function copyApiKey() {
    var input = document.getElementById("api-key-value");
    if (!input) return;
    function fallbackCopy() {
      input.select();
      try { document.execCommand("copy"); } catch (err) {}
    }
    if (navigator.clipboard && navigator.clipboard.writeText) {
      navigator.clipboard.writeText(input.value).catch(fallbackCopy);
    } else {
      fallbackCopy();
    }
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
    bindTreeDnd();
    bindTreeCollapse();
    bindFileUploadName();
    bindFilePickerInsert();
    initApiKeyForm();
    initPlayContentEditor();
    initPlayContentView();
  }
  onTurboLoad(init);
  window.WebAnsible = { openForm: openForm, showModal: showModal };
})();
