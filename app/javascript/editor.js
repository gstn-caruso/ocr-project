export function startEditor(root) {
  const controller = new AbortController();
  const { signal } = controller;
  const listen = (target, name, listener) => target.addEventListener(name, listener, { signal });
  let pollTimer;

  const state = {
    project: null, page: null, selected: null, drawing: false, gesture: null,
    dirty: false, saving: false, navigation: 0, polling: false,
    homeProjects: [], homeRequest: 0, deleteIds: [],
  };
  const ui = {};
  for (const element of root.querySelectorAll("[id]")) ui[element.id] = element;
  const exportDialog = ui["export-dialog"];
  const exportsByProject = new Map();
  let exportingProject = null;
  let exportScopeProject = null;

  function element(tag, className, text) {
    const node = document.createElement(tag);
    if (className) node.className = className;
    if (text !== undefined) node.textContent = text;
    return node;
  }

  let noticeTimer;
  function notice(message, error = false) {
    ui.notice.textContent = message;
    ui.notice.dataset.error = error;
    ui.notice.hidden = false;
    clearTimeout(noticeTimer);
    noticeTimer = setTimeout(() => { ui.notice.hidden = true; }, 4000);
  }

  async function api(url, options = {}) {
    const headers = new Headers(options.headers);
    if (options.method && options.method !== "GET") {
      headers.set("X-CSRF-Token", document.querySelector('meta[name="csrf-token"]').content);
    }
    const response = await fetch(url, { ...options, headers, signal });
    const data = await response.json();
    if (!response.ok) {
      const error = new Error(data.error);
      error.status = response.status;
      throw error;
    }
    return data;
  }

  function send(url, method, data) {
    return api(url, { method, headers: { "Content-Type": "application/json" }, body: JSON.stringify(data) });
  }

  function projectUrl(id = state.project.id) {
    return `/api/projects/${id}`;
  }

  function pageUrl(number = state.page.number, id = state.project.id) {
    return `${projectUrl(id)}/pages/${number}`;
  }

  function openProject(id) {
    if (location.hash === `#${id}`) restoreRoute();
    else location.hash = id;
  }

  async function restoreRoute() {
    const navigation = ++state.navigation;
    if (exportDialog.open) exportDialog.close();
    state.project = null;
    state.page = null;
    state.dirty = false;
    state.gesture = null;
    const id = location.hash.slice(1);
    ui.editor.hidden = true;
    ui.home.hidden = Boolean(id);
    try {
      if (!id) {
        document.title = "Mesa OCR";
        await refreshHome();
        return;
      }
      const project = await api(projectUrl(id));
      if (navigation !== state.navigation) return;
      state.project = project;
      updateExportActivity();
      ui["page-filter"].value = "all";
      ui.editor.hidden = false;
      ui["document-title"].textContent = project.name;
      document.title = `${project.name} · Mesa OCR`;
      await showPage(project.last_page);
    } catch (error) {
      notice(error.message, true);
      if (navigation === state.navigation && id) location.hash = "";
    }
  }

  for (const link of root.querySelectorAll('.brand, .back')) {
    listen(link, "click", (event) => {
      if (state.saving) {
        event.preventDefault();
        return;
      }
      if (!state.dirty) return;
      event.preventDefault();
      notice("Guardá la transcripción antes de volver a proyectos.", true);
    });
  }

  async function refreshHome() {
    const request = ++state.homeRequest;
    const result = await api("/api/projects");
    if (location.hash || request !== state.homeRequest) return;
    state.homeProjects = result.projects;
    ui["empty-projects"].hidden = result.projects.length > 0;
    ui["delete-all-projects"].hidden = result.projects.length === 0;
    ui["project-grid"].replaceChildren(...result.projects.map(projectCard));
  }

  function projectCard(project) {
    const card = element("article", "project-card");
    const link = element("a", "project-card-link");
    link.href = `#${project.id}`;
    const cover = element("div", "cover");
    const image = element("img");
    image.alt = "";
    image.src = `${pageUrl(1, project.id)}/image`;
    image.loading = "lazy";
    cover.append(image);
    const body = element("div", "project-card-body");
    body.append(element("h2", "", project.name));
    body.append(element("p", "small muted", `${project.total} páginas · ${project.reviewed} revisadas`));
    const progress = element("progress");
    progress.max = project.total;
    progress.value = project.detected;
    progress.setAttribute("aria-label", "Páginas detectadas");
    const progressText = project.mode === "running"
      ? `Detectando · ${project.detected}/${project.total}`
      : project.mode === "paused" ? "Detección pausada" : `Continuar en página ${project.last_page}`;
    body.append(progress, element("p", "small muted", progressText));
    link.append(cover, body);
    const actions = element("div", "project-card-actions");
    const remove = element("button", "danger", "Eliminar");
    remove.setAttribute("aria-label", `Eliminar proyecto ${project.name}`);
    listen(remove, "click", () => confirmProjectDeletion([project], false));
    actions.append(remove);
    card.append(link, actions);
    return card;
  }

  function confirmProjectDeletion(projects, all) {
    if (projects.length === 0) return;
    state.deleteIds = projects.map(({ id }) => id);
    ui["delete-project-title"].textContent = all ? "¿Eliminar todos los proyectos?" : "¿Eliminar este proyecto?";
    ui["delete-project-selection"].textContent = all
      ? `${projects.length} ${projects.length === 1 ? "proyecto guardado" : "proyectos guardados"}.`
      : projects[0].name;
    ui["delete-project-confirm"].textContent = all ? "Eliminar todos" : "Eliminar proyecto";
    ui["delete-project-error"].hidden = true;
    ui["delete-project-dialog"].showModal();
  }

  listen(ui["delete-all-projects"], "click", () => confirmProjectDeletion(state.homeProjects, true));
  listen(ui["delete-project-cancel"], "click", () => ui["delete-project-dialog"].close());
  listen(ui["delete-project-dialog"], "cancel", (event) => {
    if (ui["delete-project-confirm"].disabled) event.preventDefault();
  });
  listen(ui["delete-project-form"], "submit", async (event) => {
    event.preventDefault();
    const confirm = ui["delete-project-confirm"];
    const cancel = ui["delete-project-cancel"];
    const error = ui["delete-project-error"];
    if (confirm.disabled) return;
    confirm.disabled = cancel.disabled = true;
    error.hidden = true;
    try {
      const { deleted } = await send("/api/projects", "DELETE", { ids: state.deleteIds });
      ui["delete-project-dialog"].close();
      notice(deleted === 1 ? "Proyecto eliminado" : `Se eliminaron ${deleted} proyectos`);
    } catch (failure) {
      error.textContent = failure.message;
      error.hidden = false;
    } finally {
      confirm.disabled = cancel.disabled = false;
      refreshHome().catch((failure) => notice(failure.message, true));
    }
  });

  listen(ui["open-pdf"], "change", async (event) => {
    const [file] = event.target.files;
    if (!file) return;
    event.target.disabled = true;
    notice("Abriendo PDF…");
    try {
      const form = new FormData();
      form.append("pdf", file);
      const project = await api("/api/projects", { method: "POST", body: form });
      ui.notice.hidden = true;
      openProject(project.id);
    } catch (error) {
      notice(error.message, true);
    } finally {
      event.target.value = "";
      event.target.disabled = false;
    }
  });

  async function showPage(number) {
    if (!state.project || !Number.isInteger(number) || number < 1 || number > state.project.total) return;
    if (state.page && (state.saving || state.gesture)) return;
    if (state.dirty) {
      notice("Guardá la transcripción antes de cambiar de página.", true);
      ui["page-input"].value = state.page.number;
      return;
    }
    const id = state.project.id;
    const navigation = ++state.navigation;
    ui["page-input"].value = number;
    try {
      const page = await api(`${pageUrl(number, id)}?focus=1`);
      if (navigation !== state.navigation || state.project?.id !== id) return;
      state.page = page;
      state.selected = null;
      state.drawing = false;
      ui["page-image"].alt = `Página ${number} del PDF`;
      ui.paper.hidden = true;
      ui["page-image"].src = `${pageUrl(number, id)}/image`;
      if (ui["page-image"].complete && ui["page-image"].naturalWidth) ui.paper.hidden = false;
      ui["canvas-scroll"].scrollTo(0, 0);
      updateEditor(true);
      await refreshProject();
    } catch (error) {
      if (navigation === state.navigation) notice(error.message, true);
    }
  }

  listen(ui["page-image"], "load", () => { ui.paper.hidden = false; });
  listen(ui["page-image"], "error", () => { notice("No se pudo mostrar la página.", true); });

  async function refreshProject() {
    if (!state.project || !state.page || state.polling) return;
    const id = state.project.id;
    const number = state.page.number;
    const navigation = state.navigation;
    state.polling = true;
    try {
      const [project, page] = await Promise.all([api(projectUrl(id)), api(pageUrl(number, id))]);
      if (state.project?.id !== id || state.navigation !== navigation) return;
      const sameIndex = JSON.stringify(state.project.index) === JSON.stringify(project.index);
      state.project = project;
      if (!sameIndex) updatePageList();
      updateProjectStatus();
      if (!sameIndex && exportDialog.open && !exportingProject) updateExportDialog();
      if (state.gesture || state.saving || state.dirty) return;
      const changed = ["revision", "error", "queued", "detected"].some((key) => page[key] !== state.page[key]);
      if (changed) {
        state.page = page;
        updateEditor();
      }
    } finally {
      state.polling = false;
    }
  }

  function updateProjectStatus() {
    const project = state.project;
    const progress = [`${project.detected}/${project.total} detectadas`, `${project.reviewed} revisadas`];
    if (project.mode === "running") progress.push(`${project.pending} en cola`);
    if (project.errors) progress.push(`${project.errors} con error`);
    ui["document-progress"].textContent = progress.join(" · ");
    ui.pause.hidden = project.mode === "idle";
    ui.pause.textContent = project.mode === "paused" ? "Reanudar" : "Pausar";
    ui.cancel.hidden = project.mode === "idle";
    const detectedAll = project.detected === project.total;
    ui["detect-book"].textContent = detectedAll ? "Volver a detectar todo" : "Detectar todo el PDF";
    ui["detect-book"].disabled = project.mode !== "idle";
    ui["apply-examples"].disabled = project.examples === 0;
    if (exportDialog.open && !exportingProject) updateExportDialog();
    if (state.page) updatePageStatus();
  }

  function updatePageList(scrollToCurrent = false) {
    const project = state.project;
    const filter = ui["page-filter"].value;
    const pageList = ui["page-list"];
    const { scrollTop, scrollLeft } = pageList;
    const focused = pageList.contains(document.activeElement) ? document.activeElement.dataset.number : null;
    const rows = [];
    for (let number = 1; number <= project.total; number++) {
      const status = project.index[number] || {};
      if (filter === "review" && (!status.detected || status.approved)) continue;
      if (filter === "undetected" && status.detected) continue;
      if (filter === "attention" && !status.needs_review) continue;
      const row = element("button", "", `Página ${number}`);
      row.dataset.number = number;
      if (number === state.page?.number) row.setAttribute("aria-current", "true");
      const dot = element("span", "state-dot");
      dot.dataset.status = status.error ? "error" : status.approved ? "approved"
        : status.needs_review ? "attention" : status.detected ? "detected" : "";
      dot.title = { error: "Error de detección", approved: "Revisada", attention: "Con alertas", detected: "Detectada" }[dot.dataset.status] || "Sin detectar";
      row.setAttribute("aria-label", `Página ${number} · ${dot.title}`);
      row.append(dot);
      rows.push(row);
    }
    pageList.replaceChildren(...rows);
    pageList.scrollTo(scrollLeft, scrollTop);
    if (focused) pageList.querySelector(`[data-number="${focused}"]`)?.focus({ preventScroll: true });
    if (scrollToCurrent) {
      const current = pageList.querySelector('[aria-current=true]');
      if (current) {
        const minLeft = current.offsetLeft + current.offsetWidth - pageList.clientWidth;
        const minTop = current.offsetTop + current.offsetHeight - pageList.clientHeight;
        const left = Math.min(current.offsetLeft, Math.max(pageList.scrollLeft, minLeft));
        const top = Math.min(current.offsetTop, Math.max(pageList.scrollTop, minTop));
        pageList.scrollTo(left, top);
      }
    }
    ui["page-count"].textContent = filter === "all" ? String(project.total) : `${rows.length}/${project.total}`;
  }

  function updatePageStatus() {
    const page = state.page;
    let status = "undetected";
    let message = "Sin detectar";
    if (page.error) {
      status = "error";
      message = page.error;
    } else if (page.queued) {
      status = "queued";
      message = state.project.mode === "paused" ? "Detección pausada" : "En cola de detección";
    } else if (page.approved) {
      status = "approved";
      message = "Revisada";
    } else if (page.needs_review) {
      status = "attention";
      message = "Revisar zonas con alertas";
    } else if (page.detected) {
      status = "detected";
      message = "Zonas detectadas";
    }
    ui["page-state"].dataset.status = status;
    ui["page-state"].textContent = message;
  }

  function updateEditor(scrollToCurrent = false) {
    const page = state.page;
    ui["page-input"].max = state.project.total;
    ui["prev-page"].disabled = page.number <= 1;
    ui["next-page"].disabled = page.number >= state.project.total;
    ui.approve.textContent = page.approved ? "Volver a revisar" : "Marcar como revisada";
    ui.approve.disabled = state.saving || (!page.detected && page.zones.length === 0);
    ui["save-example"].disabled = !page.approved || page.zones.length === 0;
    ui.draw.setAttribute("aria-pressed", state.drawing);
    ui.overlay.classList.toggle("drawing", state.drawing);
    updateProjectStatus();
    if (scrollToCurrent) updatePageList(true);
    updateZones();
  }

  function setBox(node, box) {
    const [left, top, right, bottom] = box;
    node.style.left = `${left * 100}%`;
    node.style.top = `${top * 100}%`;
    node.style.width = `${(right - left) * 100}%`;
    node.style.height = `${(bottom - top) * 100}%`;
  }

  function updateZones() {
    const zones = state.page.zones;
    if (!zones.some((zone) => zone.id === state.selected)) state.selected = null;
    ui["zone-count"].textContent = String(zones.length);
    ui["zones-empty"].hidden = zones.length > 0 || state.page.detected;
    const list = [];
    const boxes = [];
    zones.forEach((zone, index) => {
      const active = state.selected === zone.id;
      const label = `${index + 1}. ${state.options.kinds[zone.kind]}`;
      const box = element("div", "zone");
      box.dataset.zone = zone.id;
      box.dataset.kind = zone.kind;
      box.setAttribute("aria-selected", active);
      box.append(element("span", "zone-label", String(index + 1)), element("span", "handle"));
      setBox(box, zone.box);
      boxes.push(box);

      const row = element("button");
      row.dataset.zone = zone.id;
      row.setAttribute("aria-pressed", active);
      const chip = element("span", "zone-chip");
      chip.dataset.kind = zone.kind;
      const origin = zone.source === "manual" ? "Manual" : zone.source === "example" ? `Ej. pág. ${zone.example_page}`
        : ["crop", "fallback"].includes(zone.source) ? "Revisar"
        : zone.confidence ? `${Math.round(zone.confidence * 100)} %` : "";
      row.append(chip, element("span", "", label), element("span", "zone-score", origin));
      list.push(row);
    });
    const scroll = ui["zone-list"].scrollTop;
    const focused = ui["zone-list"].contains(document.activeElement) ? document.activeElement.dataset.zone : null;
    ui.overlay.replaceChildren(...boxes);
    ui["zone-list"].replaceChildren(...list);
    ui["zone-list"].scrollTop = scroll;
    if (focused) ui["zone-list"].querySelector(`[data-zone="${focused}"]`)?.focus({ preventScroll: true });

    const index = zones.findIndex((zone) => zone.id === state.selected);
    const zone = zones[index];
    ui["zone-details"].hidden = !zone;
    if (!zone) return;
    ui["zone-kind"].value = zone.kind;
    if (!state.dirty) ui["zone-text"].value = zone.text ?? "";
    ui["zone-up"].disabled = index === 0;
    ui["zone-down"].disabled = index === zones.length - 1;
    ui["zone-ocr"].hidden = !["title", "text"].includes(zone.kind);
    updateTranscriptionControls();
  }

  function updateTranscriptionControls() {
    ui["zone-text"].readOnly = state.saving;
    ui["zone-ocr-language"].disabled = state.saving;
    ui["zone-ocr-run"].disabled = state.saving || state.dirty || !ui["zone-ocr-language"].value;
    ui["text-save"].disabled = state.saving || !state.dirty;
    ui["text-discard"].hidden = !state.dirty;
    ui["text-discard"].disabled = state.saving;
  }

  function selectZone(id) {
    if (state.saving) return false;
    if (state.dirty && id !== state.selected) {
      notice("Guardá la transcripción antes de seleccionar otra zona.", true);
      return false;
    }
    state.selected = id;
    updateZones();
    return true;
  }

  async function editPage(endpoint, values, afterSave) {
    if (state.saving) return;
    const id = state.project.id;
    const number = state.page.number;
    state.saving = true;
    updateTranscriptionControls();
    try {
      const page = await send(`${pageUrl()}/${endpoint}`, "PUT", { revision: state.page.revision, ...values });
      if (state.project?.id !== id || state.page?.number !== number) return;
      state.page = page;
      afterSave?.(page);
      notice("Guardado");
      return page;
    } catch (error) {
      notice(error.message, true);
      if (error.status === 409 && state.project?.id === id && state.page?.number === number) {
        const latest = await api(pageUrl());
        if (state.dirty && !latest.zones.some((zone) => zone.id === state.selected)) {
          notice("La zona ya no existe. Podés copiar la transcripción o descartar los cambios.", true);
        } else {
          state.page = latest;
        }
      }
    } finally {
      state.saving = false;
      if (state.project?.id === id && state.page?.number === number) {
        updateEditor();
        refreshProject().catch((error) => notice(error.message, true));
      }
    }
  }

  function saveLayout(zones, selectNew = false) {
    const values = zones.map(({ id, kind, box }) => ({ id, kind, box }));
    editPage("layout", { zones: values }, (page) => {
      if (selectNew) state.selected = page.zones.at(-1)?.id;
    });
  }

  function updateZone(transform) {
    if (!state.selected) return;
    saveLayout(state.page.zones.map((zone) => zone.id === state.selected ? transform(zone) : zone));
  }

  function reorder(offset) {
    const zones = state.page.zones.slice();
    const position = zones.findIndex((zone) => zone.id === state.selected);
    const target = position + offset;
    if (position < 0 || target < 0 || target >= zones.length) return;
    [zones[position], zones[target]] = [zones[target], zones[position]];
    saveLayout(zones);
  }

  listen(ui["zone-list"], "click", (event) => {
    const row = event.target.closest("[data-zone]");
    if (row) selectZone(row.dataset.zone);
  });
  listen(ui["zone-kind"], "change", (event) => updateZone((zone) => ({ ...zone, kind: event.target.value })));
  listen(ui["zone-up"], "click", () => reorder(-1));
  listen(ui["zone-down"], "click", () => reorder(1));
  function deleteSelectedZone() {
    if (!state.selected || state.saving || state.gesture) return;
    if (state.dirty) {
      notice("Guardá la transcripción antes de eliminar la zona.", true);
      return;
    }
    saveLayout(state.page.zones.filter((zone) => zone.id !== state.selected));
  }

  listen(ui["zone-delete"], "click", deleteSelectedZone);
  listen(ui.editor, "keydown", (event) => {
    if (event.key !== "Delete" || event.repeat || event.altKey || event.ctrlKey || event.metaKey || event.shiftKey) return;
    if (!state.selected || event.target.closest("input, textarea, select, [contenteditable]")) return;
    event.preventDefault();
    deleteSelectedZone();
  });
  listen(ui["zone-text"], "input", () => {
    state.dirty = true;
    updateTranscriptionControls();
  });
  listen(ui["text-save"], "click", () => {
    editPage("text", { id: state.selected, text: ui["zone-text"].value }, () => { state.dirty = false; });
  });
  listen(ui["text-discard"], "click", () => {
    state.dirty = false;
    updateZones();
    refreshProject().catch((error) => notice(error.message, true));
  });
  listen(ui["zone-ocr-run"], "click", async () => {
    if (state.saving || state.dirty || state.gesture) return;
    const zone = state.page.zones.find((entry) => entry.id === state.selected);
    if (!zone || !["title", "text"].includes(zone.kind)) return;

    const navigation = state.navigation;
    const number = state.page.number;
    const isCurrentPage = () => state.navigation === navigation && state.page?.number === number;
    const button = ui["zone-ocr-run"];
    state.saving = true;
    button.textContent = "Reconociendo…";
    updateTranscriptionControls();
    try {
      const { text } = await send(`${pageUrl()}/recognize`, "POST", {
        revision: state.page.revision, id: zone.id, language: ui["zone-ocr-language"].value,
      });
      if (!isCurrentPage()) return;
      ui["zone-text"].value = text;
      state.dirty = text !== (zone.text ?? "");
      notice(state.dirty ? "Texto reconocido. Guardá la transcripción para conservarlo." : "El OCR devolvió la misma transcripción.");
    } catch (error) {
      if (isCurrentPage()) notice(error.message, true);
    } finally {
      state.saving = false;
      button.textContent = "Rehacer OCR";
      updateTranscriptionControls();
      refreshProject().catch((error) => notice(error.message, true));
    }
  });
  listen(ui.approve, "click", async () => {
    if (state.dirty) return notice("Guardá la transcripción antes de revisar la página.", true);
    const page = await editPage("review", { approved: !state.page.approved });
    if (page?.approved) await showPage(page.number + 1);
  });

  listen(ui.draw, "click", () => {
    state.drawing = !state.drawing;
    updateEditor();
  });
  listen(ui.zoom, "click", () => {
    const active = ui.paper.classList.toggle("zoom");
    ui.zoom.setAttribute("aria-pressed", active);
    ui.zoom.textContent = active ? "Ajustar" : "Ampliar";
  });

  function point(event) {
    const bounds = ui.overlay.getBoundingClientRect();
    const limit = (value) => Math.min(1, Math.max(0, value));
    return [limit((event.clientX - bounds.left) / bounds.width), limit((event.clientY - bounds.top) / bounds.height)];
  }

  listen(ui.overlay, "pointerdown", (event) => {
    if (event.button !== 0 || state.saving) return;
    const start = point(event);
    const target = event.target.closest("[data-zone]");
    if (state.drawing && !state.dirty) {
      const box = element("div", "zone");
      box.dataset.kind = "text";
      setBox(box, [...start, ...start]);
      ui.overlay.append(box);
      state.gesture = { mode: "draw", box, start, position: [...start, ...start] };
    } else if (target) {
      if (!selectZone(target.dataset.zone) || state.dirty) return;
      ui.overlay.focus({ preventScroll: true });
      const zone = state.page.zones.find((entry) => entry.id === target.dataset.zone);
      const box = ui.overlay.querySelector(`[data-zone="${zone.id}"]`);
      const mode = event.target.classList.contains("handle") ? "resize" : "move";
      state.gesture = { mode, box, start, original: zone.box, position: zone.box };
    } else {
      selectZone(null);
      return;
    }
    event.preventDefault();
    state.gesture.pointer = event.pointerId;
    ui.overlay.setPointerCapture(event.pointerId);
  });

  listen(ui.overlay, "pointermove", (event) => {
    const gesture = state.gesture;
    if (!gesture || gesture.pointer !== event.pointerId) return;
    const [x, y] = point(event);
    const [startX, startY] = gesture.start;
    if (gesture.mode === "draw") {
      gesture.position = [Math.min(x, startX), Math.min(y, startY), Math.max(x, startX), Math.max(y, startY)];
    } else {
      const [left, top, right, bottom] = gesture.original;
      const dx = x - startX;
      const dy = y - startY;
      if (gesture.mode === "resize") {
        gesture.position = [left, top, Math.min(1, Math.max(left + 0.005, right + dx)),
          Math.min(1, Math.max(top + 0.005, bottom + dy))];
      } else {
        const newX = Math.max(-left, Math.min(1 - right, dx));
        const newY = Math.max(-top, Math.min(1 - bottom, dy));
        gesture.position = [left + newX, top + newY, right + newX, bottom + newY];
      }
    }
    setBox(gesture.box, gesture.position);
  });

  function endGesture(event, cancel = false) {
    const gesture = state.gesture;
    if (!gesture || gesture.pointer !== event.pointerId) return;
    state.gesture = null;
    const box = gesture.position;
    const moved = gesture.mode === "draw" || box.some((value, index) => Math.abs(value - gesture.original[index]) > 0.001);
    const valid = box[2] - box[0] >= 0.004 && box[3] - box[1] >= 0.004;
    if (!cancel && moved && valid) {
      const rounded = box.map((value) => Math.max(0, Math.min(1, Number(value.toFixed(6)))));
      if (gesture.mode === "draw") {
        state.drawing = false;
        saveLayout([...state.page.zones, { kind: "text", box: rounded }], true);
      } else {
        updateZone((zone) => ({ ...zone, box: rounded }));
      }
    }
    updateEditor();
  }

  listen(ui.overlay, "pointerup", (event) => endGesture(event));
  listen(ui.overlay, "pointercancel", (event) => endGesture(event, true));

  listen(ui["page-list"], "click", (event) => {
    const row = event.target.closest("[data-number]");
    if (row) showPage(Number(row.dataset.number));
  });
  listen(ui["page-filter"], "change", () => updatePageList(true));
  listen(ui["page-input"], "change", (event) => showPage(Number(event.target.value)));
  listen(ui["prev-page"], "click", () => showPage(state.page.number - 1));
  listen(ui["next-page"], "click", () => showPage(state.page.number + 1));

  async function job(endpoint, data) {
    try {
      await send(`${projectUrl()}/${endpoint}`, "POST", data);
      await refreshProject();
    } catch (error) {
      notice(error.message, true);
    }
  }

  listen(ui.detect, "click", () => {
    if (state.page) job("detect", { scope: "page", page: state.page.number });
  });
  listen(ui["detect-book"], "click", () => {
    if (!state.page) return;
    const scope = state.project.detected === state.project.total ? "book" : "pending";
    job("detect", { scope, page: state.page.number });
  });
  listen(ui.pause, "click", () => job("queue", { action: state.project.mode === "paused" ? "resume" : "pause" }));
  listen(ui.cancel, "click", () => job("queue", { action: "cancel" }));

  async function examples(action) {
    try {
      const result = await send(`${projectUrl()}/examples`, "POST", { action, page: state.page.number });
      if (action === "save") notice("Ejemplo guardado");
      else notice(result.changed ? `Sugerencias nuevas en ${result.changed} páginas` : "Sin coincidencias claras para actualizar");
      await refreshProject();
    } catch (error) {
      notice(error.message, true);
    }
  }

  listen(ui["save-example"], "click", () => examples("save"));
  listen(ui["apply-examples"], "click", () => examples("apply"));

  function createOption(value, label) {
    const option = element("option", "", label);
    option.value = value;
    return option;
  }

  function exportOptions() {
    const options = state.options;
    ui["zone-kind"].replaceChildren(...Object.entries(options.kinds).map(([id, name]) => createOption(id, name)));
    const languageNames = { spa: "Español", eng: "Inglés", por: "Portugués", fra: "Francés", deu: "Alemán", ita: "Italiano" };
    const preferred = ["spa", "eng"].find((language) => options.languages.includes(language));
    for (const select of [ui["ocr-language"], ui["zone-ocr-language"]]) {
      select.replaceChildren(...options.languages.map((language) => createOption(language, languageNames[language] || language)));
      if (preferred) select.value = preferred;
    }
    for (const [id, name] of Object.entries(options.kinds)) {
      if (id === "ignore") continue;
      const label = element("label", "check", name);
      const checkbox = element("input");
      checkbox.type = "checkbox";
      checkbox.value = id;
      checkbox.checked = !options.ignored.includes(id);
      label.prepend(checkbox);
      ui["export-categories"].append(label);
    }
  }

  function exportPageNumbers(total) {
    if (ui["export-all"].checked) return Array.from({ length: total }, (_, index) => index + 1);

    const numbers = new Set();
    for (const part of ui["export-range"].value.split(",")) {
      const range = part.trim().match(/^(\d+)(?:\s*-\s*(\d+))?$/);
      if (!range) return null;

      const first = Number(range[1]);
      const last = Number(range[2] ?? range[1]);
      if (first < 1 || last < first || last > total) return null;

      for (let number = first; number <= last; number++) numbers.add(number);
    }
    return [...numbers];
  }

  function pendingExportPages(project, pages) {
    let unreviewed = 0;
    let missingLayout = 0;
    for (const number of pages) {
      const page = project.index[number];
      if (!page?.approved) unreviewed++;
      if (!page?.reviewable) missingLayout++;
    }
    return { unreviewed, missingLayout };
  }

  function updateExportActivity() {
    const activity = exportsByProject.get(state.project?.id);
    ui["export-activity"].textContent = activity?.message || "";
    ui["export-activity"].hidden = !activity?.message;
    ui["latest-download"].hidden = !activity?.result;
    if (activity?.result) {
      ui["latest-download"].href = activity.result.url;
      ui["latest-download"].download = activity.result.filename;
    }
  }

  function showExportResult(result) {
    ui["export-path"].textContent = result.path;
    ui["markdown-preview"].textContent = result.markdown.slice(0, 12000);
    ui.download.href = result.url;
    ui.download.download = result.filename;
    ui["export-result"].hidden = false;
  }

  function updateExportDialog() {
    const project = state.project;
    const all = ui["export-all"].checked;
    const range = ui["export-range"];
    const pages = exportPageNumbers(project.total);
    const invalid = !pages && range.value.trim() !== "";
    ui["export-range-fields"].hidden = all;
    range.disabled = all;
    range.setAttribute("aria-invalid", String(invalid));
    ui["export-range-error"].textContent = `Ingresá números del 1 al ${project.total} y rangos en orden ascendente.`;
    ui["export-range-error"].hidden = !invalid;

    const count = pages?.length || 0;
    const { unreviewed, missingLayout } = pendingExportPages(project, pages || []);
    ui["export-count"].textContent = count ? `${count} ${count === 1 ? "página" : "páginas"} en un archivo .md` : "";
    ui["approval-warning"].hidden = unreviewed === 0;
    exportDialog.setAttribute("aria-describedby", unreviewed > 0
      ? "unreviewed-count export-preparation export-count" : "export-count");
    ui["export-run"].textContent = unreviewed > 0 ? "Aprobar y exportar .md" : "Exportar .md";
    ui["export-run"].disabled = !pages;

    ui["unreviewed-count"].textContent = unreviewed === 1
      ? "Hay 1 página sin revisar en la exportación."
      : `Hay ${unreviewed} páginas sin revisar en la exportación.`;
    const detail = ui["export-preparation"];
    if (missingLayout > 0) {
      const pending = `${missingLayout} ${missingLayout === 1 ? "página" : "páginas"}`;
      detail.textContent = `Se detectarán las zonas de ${pending} y se aprobarán las páginas pendientes de la exportación.`;
    } else {
      detail.textContent = "Se aprobarán las páginas pendientes con sus zonas actuales.";
    }
  }

  function openExport() {
    if (!state.project) return;
    if (exportingProject === state.project.id) return exportDialog.showModal();
    if (exportingProject) return notice("Ya hay una exportación en curso en otro proyecto.");
    if (state.saving) return notice("Esperá a que se guarden los cambios antes de exportar.");
    if (state.dirty) return notice("Guardá la transcripción antes de exportar.", true);
    if (exportScopeProject !== state.project.id) {
      ui["export-all"].checked = true;
      ui["export-range"].value = "";
      exportScopeProject = state.project.id;
    }
    ui["export-close"].textContent = "Cancelar";
    ui["export-result"].hidden = true;
    ui["export-status"].hidden = true;
    const previous = exportsByProject.get(state.project.id)?.result;
    if (previous) showExportResult(previous);
    updateExportDialog();
    exportDialog.showModal();
  }

  listen(ui["export-open"], "click", openExport);
  listen(ui["export-close"], "click", () => exportDialog.close());
  listen(ui["export-scope"], "change", updateExportDialog);
  listen(ui["export-range"], "input", updateExportDialog);
  listen(ui["export-form"], "submit", async (event) => {
    event.preventDefault();
    if (exportingProject || ui["export-run"].disabled) return;
    const id = state.project.id;
    const status = ui["export-status"];
    const ignored = Array.from(ui["export-categories"].querySelectorAll("input:not(:checked)"), (checkbox) => checkbox.value);
    const pages = exportPageNumbers(state.project.total);
    if (!pages) return;
    const { unreviewed, missingLayout } = pendingExportPages(state.project, pages);
    const settings = {
      language: ui["ocr-language"].value,
      ignored,
      force_ocr: ui["force-ocr"].checked,
      confirmed_unreviewed: unreviewed,
    };
    if (ui["export-selected"].checked) settings.page_numbers = pages;
    exportingProject = id;
    ui["export-result"].hidden = true;
    ui["export-run"].disabled = true;
    ui["export-scope"].disabled = ui["export-range"].disabled = true;
    ui["ocr-language"].disabled = ui["export-categories"].disabled = ui["force-ocr"].disabled = true;
    status.textContent = missingLayout > 0
      ? "Detectando las zonas pendientes y preparando el Markdown…"
      : "Reconociendo las zonas seleccionadas antes de guardar el Markdown…";
    status.hidden = false;
    exportsByProject.set(id, { message: "Exportando Markdown…" });
    updateExportActivity();
    ui["export-close"].textContent = "Cerrar";
    exportDialog.close();
    try {
      const result = await send(`${projectUrl(id)}/export`, "POST", settings);
      result.url = `${projectUrl(id)}/exports/${result.key}/download`;
      exportsByProject.set(id, { message: "Markdown guardado", result });
      if (state.project?.id === id) showExportResult(result);
      status.hidden = true;
      const link = element("a");
      link.href = result.url;
      link.download = result.filename;
      root.append(link);
      link.click();
      link.remove();
    } catch (error) {
      exportsByProject.set(id, { message: error.message });
      if (state.project?.id === id) status.textContent = error.message;
    } finally {
      exportingProject = null;
      ui["export-scope"].disabled = false;
      ui["ocr-language"].disabled = ui["export-categories"].disabled = ui["force-ocr"].disabled = false;
      updateExportActivity();
      if (state.project?.id === id) {
        updateExportDialog();
        refreshProject().catch((error) => notice(error.message, true));
      }
    }
  });
  async function initialize() {
    try {
      state.options = await api("/api/options");
      if (signal.aborted) return;
      exportOptions();
      listen(window, "hashchange", restoreRoute);
      await restoreRoute();
      if (signal.aborted) return;
      pollTimer = setInterval(() => {
        if (state.project && state.page && !document.hidden) refreshProject().catch(console.error);
        if (!state.project && !document.hidden && ui["project-grid"].textContent.includes("Detectando")) refreshHome().catch(console.error);
      }, 1400);
    } catch (error) {
      if (!signal.aborted) notice(error.message, true);
    }
  }

  initialize();
  return () => {
    controller.abort();
    clearInterval(pollTimer);
    clearTimeout(noticeTimer);
  };
}
