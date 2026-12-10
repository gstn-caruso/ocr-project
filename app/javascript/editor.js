import { pdfPreview, previewZoom, resizePanels } from "editor_viewport";

export function startEditor(root) {
  const controller = new AbortController();
  const { signal } = controller;
  const listen = (target, name, listener) => target.addEventListener(name, listener, { signal });
  let pollTimer;

  const state = {
    project: null, page: null, selected: null, drawing: false, gesture: null,
    dirty: false, saving: "", projectTask: null, navigation: 0, polling: false,
    loadingPage: false, pageLoadError: null, doublePage: false,
    homeProjects: [], homeRequest: 0, deleteIds: [],
  };
  const ui = {};
  for (const element of root.querySelectorAll("[id]")) ui[element.id] = element;
  const jobMessages = JSON.parse(ui.editor.dataset.jobMessages);
  const spreadPreference = "mesa-ocr-double-page";
  try {
    state.doublePage = localStorage.getItem(spreadPreference) === "true";
  } catch {
    // The viewer also works when browser storage is unavailable.
  }
  resizePanels(ui.workspace, [ui["pages-resize"], ui["inspector-resize"]], signal);
  const preview = pdfPreview(ui, signal, () => {
    updateControls();
    zoom.update();
  });
  const zoom = previewZoom(ui, preview, signal);
  const exportDialog = ui["export-dialog"];
  const jobsDialog = ui["export-jobs-dialog"];
  const schedulingOcr = new Map();
  const autoApplyOcr = new Set();
  const schedulingExports = new Set();
  let exportScopeProject = null;

  function element(tag, className, text) {
    const node = document.createElement(tag);
    if (className) node.className = className;
    if (text !== undefined) node.textContent = text;
    return node;
  }

  function setText(node, text) {
    if (node.textContent !== text) node.textContent = text;
  }

  function setButtonAccent(button, accented) {
    button.classList.toggle("spectrum-Button--accent", accented);
    button.classList.toggle("spectrum-Button--secondary", !accented);
  }

  function jobText(name, values = {}) {
    return jobMessages[name].replace(/%\{(\w+)\}/g, (_, key) => String(values[key]));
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
    const endpoint = new URL(url, location.origin);
    const language = document.documentElement.lang;
    if (language !== "es-AR") endpoint.searchParams.set("locale", language);
    const response = await fetch(endpoint, { ...options, headers, signal });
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
    const id = location.hash.slice(1);
    if (state.project && id !== state.project.id && (state.dirty || state.saving)) {
      history.replaceState(null, "", `#${state.project.id}`);
      notice(state.dirty ? "Guardá o descartá la transcripción para salir." : "Esperá a que termine la operación.");
      return;
    }
    const navigation = ++state.navigation;
    if (exportDialog.open) exportDialog.close();
    if (jobsDialog.open) jobsDialog.close();
    state.project = null;
    state.page = null;
    autoApplyOcr.clear();
    setDirty(false);
    state.gesture = null;
    state.pageLoadError = null;
    state.loadingPage = false;
    preview.reset();
    zoom.setEnabled(false);
    ui.editor.hidden = true;
    ui.home.hidden = Boolean(id);
    ui["route-status"].hidden = !id;
    ui["route-status"].textContent = "Abriendo proyecto…";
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
      ui["route-status"].hidden = true;
      ui.editor.hidden = false;
      updatePageList();
      ui["document-title"].textContent = project.name;
      document.title = `${project.name} · Mesa OCR`;
      await showPage(project.last_page);
    } catch (error) {
      notice(error.message, true);
      if (navigation === state.navigation && id) location.hash = "";
    }
  }

  listen(ui["back-to-projects"], "click", (event) => {
    if (!state.dirty && !state.saving) return;
    event.preventDefault();
    notice(state.dirty ? "Guardá o descartá la transcripción para salir." : "Esperá a que termine la operación.");
  });

  function protectDraft(event) {
    event.preventDefault();
    event.returnValue = true;
  }

  function setDirty(dirty) {
    if (state.dirty === dirty) return;
    state.dirty = dirty;
    if (dirty) listen(window, "beforeunload", protectDraft);
    else window.removeEventListener("beforeunload", protectDraft);
  }

  async function refreshHome() {
    const request = ++state.homeRequest;
    const result = await api("/api/projects");
    if (location.hash || request !== state.homeRequest) return;
    state.homeProjects = result.projects;
    const count = result.projects.length;
    ui["empty-projects"].hidden = count > 0;
    ui["project-library"].hidden = count === 0;
    ui["project-library-title"].textContent = count === 1 ? "1 proyecto guardado" : `${count} proyectos guardados`;
    ui["project-grid"].replaceChildren(...result.projects.map(projectCard));
  }

  function projectCard(project) {
    const card = element("article", "project-card");
    const cover = element("div", "cover");
    cover.setAttribute("aria-hidden", "true");
    const placeholder = element("span", "document-icon");
    const image = element("img");
    image.alt = "";
    image.loading = "lazy";
    listen(image, "load", () => { image.dataset.ready = "true"; });
    image.src = `${pageUrl(1, project.id)}/image`;
    cover.append(placeholder, image);
    const body = element("div", "project-card-body");
    body.append(element("h3", "", project.name));
    const pageLabel = project.total === 1 ? "página" : "páginas";
    body.append(element("p", "small muted", `${project.total} ${pageLabel} · ${project.reviewed} revisadas`));

    const detection = element("div", "project-detection");
    const detectionDetails = element("div", "project-detection-details");
    const detectionLabels = { running: "Detectando", paused: "Detección pausada" };
    detectionDetails.dataset.mode = project.mode;
    detectionDetails.append(
      element("span", "", detectionLabels[project.mode] ?? "Páginas detectadas"),
      element("span", "", `${project.detected}/${project.total}`),
    );
    const progress = element("progress");
    progress.max = project.total;
    progress.value = project.detected;
    progress.setAttribute("aria-label", "Páginas detectadas");
    detection.append(detectionDetails, progress);
    body.append(detection);

    const actions = element("div", "project-card-actions");
    const link = element("a", "project-card-link", `Continuar en página ${project.last_page}`);
    link.href = `#${project.id}`;
    link.setAttribute("aria-label", `Continuar en página ${project.last_page} de ${project.name}`);
    const arrow = element("span", "", "→");
    arrow.setAttribute("aria-hidden", "true");
    link.append(arrow);
    const remove = element("button", "spectrum-Button spectrum-Button--quiet spectrum-Button--negative spectrum-Button--sizeS", "Eliminar");
    remove.setAttribute("aria-label", `Eliminar proyecto ${project.name}`);
    listen(remove, "click", () => confirmProjectDeletion([project], false));
    actions.append(link, remove);
    card.append(cover, body, actions);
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

  for (const button of [ui["open-pdf-button"], ui["open-first-pdf"]]) {
    listen(button, "click", () => ui["open-pdf"].click());
  }
  listen(ui["open-pdf"], "change", async (event) => {
    const [file] = event.target.files;
    if (!file) return;
    ui["open-pdf-button"].disabled = ui["open-first-pdf"].disabled = true;
    ui["open-pdf-label"].textContent = "Importando PDF…";
    ui["route-status"].textContent = `Importando ${file.name}…`;
    ui["route-status"].hidden = false;
    try {
      const form = new FormData();
      form.append("pdf", file);
      let task = await api("/api/projects", { method: "POST", body: form });
      while (isPendingTask(task) && !signal.aborted) {
        setText(ui["route-status"], jobText(task.status === "running" ? "import_running" : "import_queued", { file: file.name }));
        await new Promise((resolve) => setTimeout(resolve, 1000));
        if (signal.aborted) return;
        task = await api(`/api/imports/${task.id}`);
      }
      if (task.status === "completed") openProject(task.result.project_id);
      else notice(task.error || jobText("import_error"), true);
    } catch (error) {
      notice(error.message, true);
    } finally {
      ui["route-status"].hidden = true;
      event.target.value = "";
      ui["open-pdf-button"].disabled = ui["open-first-pdf"].disabled = false;
      ui["open-pdf-label"].textContent = "Abrir PDF";
    }
  });

  async function showPage(number) {
    if (!state.project || state.loadingPage || state.saving || state.dirty || state.gesture) return;
    if (!Number.isInteger(number) || number < 1 || number > state.project.total) {
      ui["page-input"].value = state.page?.number ?? state.project.last_page;
      return;
    }
    if (number === state.page?.number && !state.pageLoadError) return;
    const id = state.project.id;
    const navigation = ++state.navigation;
    state.loadingPage = true;
    state.pageLoadError = null;
    ui["page-input"].value = number;
    updateEditor();
    try {
      const page = await api(`${pageUrl(number, id)}?focus=1`);
      if (navigation !== state.navigation || state.project?.id !== id) return;
      state.page = page;
      state.selected = null;
      autoApplyOcr.clear();
      state.drawing = false;
      renderPreview();
    } catch (error) {
      if (navigation === state.navigation) state.pageLoadError = { number, message: error.message };
    } finally {
      if (navigation === state.navigation) {
        state.loadingPage = false;
        updateEditor(true);
        refreshProject(true).catch((error) => notice(error.message, true));
      }
    }
  }

  function spreadStart(number) {
    return number % 2 === 0 ? number - 1 : number;
  }

  function adjacentPage(direction) {
    const number = state.page?.number;
    if (!number) return null;
    return state.doublePage ? spreadStart(number) + direction * 2 : number + direction;
  }

  function renderPreview() {
    const number = state.page.number;
    const first = state.doublePage ? spreadStart(number) : number;
    const numbers = [first];
    if (state.doublePage && first < state.project.total) numbers.push(first + 1);
    const changed = preview.show(numbers, number, (pageNumber) => `${pageUrl(pageNumber)}/image`, state.doublePage);
    updateControls();
    zoom.update();
    if (changed) ui["canvas-scroll"].scrollTo(0, 0);
    preview.revealActive();
  }

  listen(ui["toggle-spread"], "click", () => {
    state.doublePage = !state.doublePage;
    try {
      localStorage.setItem(spreadPreference, String(state.doublePage));
    } catch {
      // Keep the chosen view for this session.
    }
    renderPreview();
  });
  listen(ui["page-spread"], "click", (event) => {
    if (event.target.closest(".overlay") || ui["page-spread"].hasAttribute("data-navigation-locked")) return;
    const slot = event.target.closest("[data-preview-number]");
    if (slot) showPage(Number(slot.dataset.previewNumber));
  });
  listen(ui["retry-page"], "click", () => {
    if (state.pageLoadError) showPage(state.pageLoadError.number);
  });

  async function refreshProject(force = false) {
    if (!state.project || state.loadingPage || state.projectTask || state.saving || (state.polling && !force)) return;
    const id = state.project.id;
    const number = state.page?.number;
    const navigation = state.navigation;
    const request = Symbol();
    state.polling = request;
    try {
      const [project, page] = await Promise.all([api(projectUrl(id)), number ? api(pageUrl(number, id)) : null]);
      if (state.project?.id !== id || state.navigation !== navigation || state.polling !== request) return;
      const changedIndex = JSON.stringify(state.project.index) !== JSON.stringify(project.index) ||
        JSON.stringify(state.project.queued_pages) !== JSON.stringify(project.queued_pages) || state.project.mode !== project.mode;
      state.project = project;
      if (changedIndex) updatePageList();
      const changedPage = page && ["revision", "error", "detected"].some((key) => page[key] !== state.page[key]);
      if (changedPage && !state.gesture && !state.saving && !state.dirty) {
        state.page = page;
        updateZones();
      } else if (page) state.page.ocr_tasks = page.ocr_tasks;
      applyOcrWhenReady();
      updateControls();
      if (changedIndex && exportDialog.open) updateExportDialog();
    } finally {
      if (state.polling === request) state.polling = false;
    }
  }

  const pageLabels = {
    undetected: "Sin detectar", review: "Por revisar", approved: "Revisada",
    attention: "Con alertas", queued: "En cola", paused: "En pausa", error: "Error de detección",
  };

  function pageStatus(page, queued) {
    if (queued) return state.project.mode === "paused" ? "paused" : "queued";
    if (page.error) return "error";
    if (page.approved) return "approved";
    if (page.needs_review) return "attention";
    if (page.reviewable) return "review";
    return "undetected";
  }

  function nextPendingPage() {
    const { project, page } = state;
    if (!page) return null;
    for (let offset = 1; offset < project.total; offset++) {
      const number = (page.number + offset - 1) % project.total + 1;
      if (!project.index[number]?.approved) return number;
    }
    return null;
  }

  async function openNextPending(reveal = false) {
    const number = nextPendingPage();
    if (!number) return;
    if (!ui["page-list"].querySelector(`[data-number="${number}"]`)) ui["page-filter"].value = "all";
    await showPage(number);
    if (reveal && matchMedia("(max-width: 760px)").matches && state.page?.number === number) {
      ui.viewer.scrollIntoView({ block: "start" });
    }
  }

  function updatePageList(scrollToCurrent = false) {
    const project = state.project;
    const filter = ui["page-filter"].value;
    const pageList = ui["page-list"];
    const { scrollTop, scrollLeft } = pageList;
    const focused = pageList.contains(document.activeElement) ? document.activeElement.dataset.number : null;
    const queued = new Set(project.queued_pages);
    const rows = [];
    for (let number = 1; number <= project.total; number++) {
      const page = project.index[number] || {};
      if (filter === "review" && (!page.reviewable || page.approved || queued.has(number))) continue;
      if (filter === "undetected" && (page.reviewable || queued.has(number))) continue;
      if (filter === "queued" && !queued.has(number)) continue;
      if (filter === "attention" && !page.needs_review) continue;
      const status = pageStatus(page, queued.has(number));
      const row = element("button", "page-row");
      row.type = "button";
      row.dataset.number = number;
      if (number === state.page?.number) row.setAttribute("aria-current", "true");
      const label = element("span", "state-label", pageLabels[status]);
      label.dataset.status = status;
      row.append(element("span", "page-row-number", `Página ${number}`), label);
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
    ui["page-list-empty"].hidden = rows.length !== 0;
  }

  function updateControls() {
    if (!state.project) return;
    const { project, page, loadingPage, pageLoadError, dirty, saving, gesture } = state;
    const projectTask = state.projectTask?.id === project.id ? state.projectTask : null;
    const pageBusy = !page || loadingPage || Boolean(pageLoadError || saving || gesture);
    const navigationLocked = loadingPage || Boolean(saving || dirty || gesture);
    const projectExporting = exportIsActive(project);
    const queued = Boolean(page && project.queued_pages.includes(page.number));
    const reviewable = Boolean(page && (page.detected || page.zones.length));
    const editLocked = pageBusy || queued || Boolean(projectTask) || projectExporting;
    const layoutLocked = editLocked || dirty;
    const projectLocked = pageBusy || dirty || Boolean(projectTask);
    const previewVisible = Boolean(page && !pageLoadError);
    const imageReady = previewVisible && !loadingPage && preview.activeReady;
    const pending = nextPendingPage();

    ui["document-progress"].max = project.total;
    ui["document-progress"].value = project.reviewed;
    setText(ui["document-progress-label"], `${project.reviewed} de ${project.total} revisadas`);
    setText(ui["page-total"], `/ ${project.total}`);
    ui["page-input"].max = project.total;
    ui["page-input"].disabled = navigationLocked;
    ui["prev-page"].disabled = navigationLocked || !page || adjacentPage(-1) < 1;
    ui["next-page"].disabled = navigationLocked || !page || adjacentPage(1) > project.total;
    ui["prev-page"].setAttribute("aria-label", state.doublePage ? "Doble página anterior" : "Página anterior");
    ui["next-page"].setAttribute("aria-label", state.doublePage ? "Doble página siguiente" : "Página siguiente");
    ui["toggle-spread"].disabled = !previewVisible || loadingPage || Boolean(saving || gesture);
    ui["toggle-spread"].setAttribute("aria-pressed", state.doublePage);
    ui["toggle-spread"].classList.toggle("is-selected", state.doublePage);
    preview.setNavigationLocked(navigationLocked);
    ui["next-pending"].disabled = navigationLocked || !pending;
    ui["next-pending"].title = pending ? `Ir a la página ${pending}` : "";
    setText(ui["pending-hint"], dirty ? "Guardá o descartá la transcripción para cambiar de página."
      : page && !loadingPage && !pending && !page.approved ? "No quedan otras páginas pendientes." : "");
    ui["pending-hint"].hidden = !ui["pending-hint"].textContent;
    for (const row of ui["page-list"].children) row.disabled = navigationLocked;
    ui["back-to-projects"].setAttribute("aria-disabled", Boolean(dirty || saving));

    const labels = {
      undetected: "Detectá las zonas automáticamente o dibujalas sobre el PDF.",
      review: "Comprobá las categorías y el orden de lectura en el panel Zonas.",
      approved: "La página está lista para exportar.",
      attention: "Comprobá las zonas antes de marcar la página como revisada.",
      queued: "Podés seguir revisando otras páginas mientras se procesa esta.",
      paused: "Reanudá la detección desde la barra inferior para procesar esta página.",
      error: page?.error,
    };
    let status = pageStatus({ ...page, reviewable }, queued);
    let title = pageLabels[status];
    let hint = labels[status];
    if (loadingPage || !page || pageLoadError) {
      status = pageLoadError ? "error" : "busy";
      title = pageLoadError ? "No se pudo abrir la página" : "Cargando página";
      hint = pageLoadError ? "Volvé a cargarla desde el visor o elegí otra página." : "Preparando la vista previa y sus zonas.";
    } else if (saving) {
      status = "busy";
      title = "Guardando cambios";
      hint = "Podés continuar cuando se complete el guardado.";
    } else if (dirty) {
      status = "attention";
      title = "Transcripción sin guardar";
      hint = "Guardá o descartá los cambios en Zonas para continuar.";
    } else if (state.drawing) {
      status = "review";
      title = "Modo dibujo";
      hint = "Arrastrá sobre la página para crear una zona. Usá Esc para salir.";
    }
    ui["page-guidance"].dataset.status = ui["page-state"].dataset.status = status;
    setText(ui["page-state"], title);
    setText(ui["page-hint"], hint);
    setText(ui.detect, projectTask?.action === "page" ? "Poniendo en cola…"
      : queued ? (project.mode === "paused" ? "En pausa" : "En cola")
      : page?.error ? "Reintentar detección" : page?.detected ? "Volver a detectar" : "Detectar página");
    ui.detect.disabled = projectLocked || queued || projectExporting || project.mode === "paused";
    setButtonAccent(ui.detect, !ui.detect.disabled && !page?.detected);
    ui.draw.disabled = layoutLocked || !imageReady;
    ui.draw.setAttribute("aria-pressed", state.drawing);
    ui.draw.classList.toggle("is-selected", state.drawing);
    setText(ui.draw, state.drawing ? "Salir de dibujo" : "Dibujar zona");
    ui.overlay.classList.toggle("drawing", state.drawing);
    ui.overlay.classList.toggle("locked", layoutLocked);
    zoom.setEnabled(previewVisible && !loadingPage && !gesture && preview.anyReady);

    ui["page-spread"].hidden = !previewVisible;
    ui["canvas-placeholder"].hidden = previewVisible;
    setText(ui["canvas-status"], pageLoadError?.message || "Cargando vista previa del PDF…");
    ui["retry-page"].hidden = !pageLoadError;
    ui["retry-page"].disabled = navigationLocked;

    const blank = project.detected === 0;
    ui.pause.hidden = ui.cancel.hidden = project.mode === "idle";
    ui.pause.disabled = ui.cancel.disabled = Boolean(projectTask);
    setText(ui.pause, project.mode === "paused" ? "Reanudar" : "Pausar");
    setText(ui["detect-book"], projectTask?.action === "batch" ? "Poniendo en cola…" : blank ? "Detectar todo el PDF"
      : project.detected === project.total ? "Volver a detectar todo" : "Detectar pendientes");
    ui["detect-book"].disabled = projectLocked || project.mode !== "idle" || projectExporting;
    const queueMode = projectTask?.label || (project.mode === "paused" ? "Detección pausada" : "Detección en curso");
    const queueCount = `${project.pending} ${project.pending === 1 ? "página en cola" : "páginas en cola"}`;
    const counts = `${project.detected} de ${project.total} detectadas${project.errors ? ` · ${project.errors} con error` : ""}`;
    setText(ui["queue-status"], projectTask ? queueMode : project.mode === "idle" ? counts : `${queueMode} · ${queueCount}`);
    ui["queue-status"].dataset.status = projectTask ? "busy" : project.mode;

    const zonesMessage = !page || loadingPage ? "Cargando zonas…" : page.zones.length ? ""
      : page.detected ? "No se encontraron zonas. Podés dibujarlas o revisar la página así."
      : queued ? "Las zonas aparecerán cuando termine la detección." : "Todavía no hay zonas en esta página.";
    setText(ui["zones-empty"], zonesMessage);
    ui["zones-empty"].hidden = !zonesMessage;
    const reviewHint = dirty ? "Guardá o descartá el borrador antes de revisar."
      : queued ? "Disponible al terminar la detección." : !page || loadingPage ? "Cargando página…"
      : projectExporting ? "Disponible al terminar la exportación."
      : !reviewable ? "Detectá o dibujá una zona para habilitar la revisión."
      : page.approved ? ""
      : pending ? `Al confirmar, irás a la página pendiente ${pending}.` : "Al confirmar, terminás la revisión del PDF.";
    setText(ui["review-hint"], reviewHint);
    ui["review-hint"].hidden = !reviewHint;
    setText(ui.approve, saving === "review" ? "Guardando revisión…" : page?.approved ? "Reabrir revisión" : "Marcar como revisada");
    ui.approve.disabled = layoutLocked || !reviewable;
    setButtonAccent(ui.approve, !page?.approved);

    const zoneIndex = page?.zones.findIndex((zone) => zone.id === state.selected) ?? -1;
    const zone = page?.zones[zoneIndex];
    for (const row of ui["zone-list"].children) row.disabled = pageBusy || (dirty && row.dataset.zone !== state.selected);
    const ocr = selectedOcrTask();
    const comparison = zoneOcrComparison();
    const scheduled = zone && schedulingOcr.get(ocrRequestKey());
    const waitingForOcr = scheduled === "recognize" || isPendingTask(ocr);
    const waitingForComparison = scheduled === "compare" || isPendingTask(comparison);
    const zoneBusy = waitingForOcr || waitingForComparison;
    const comparableOcr = ocrResultMatchesZone(ocr, zone);
    ui["zone-kind"].disabled = ui["zone-delete"].disabled = layoutLocked || zoneBusy;
    ui["zone-up"].disabled = layoutLocked || zoneIndex <= 0;
    ui["zone-down"].disabled = layoutLocked || zoneIndex < 0 || zoneIndex >= page.zones.length - 1;
    ui["zone-text"].readOnly = editLocked;
    ui["zone-text"].disabled = Boolean(waitingForOcr);
    ui["zone-ocr-language"].disabled = layoutLocked || zoneBusy;
    ui["zone-ocr-model"].disabled = layoutLocked || zoneBusy;
    ui["zone-ocr-run"].disabled = layoutLocked || zoneBusy || !ui["zone-ocr-language"].value;
    ui["zone-ocr-compare"].disabled = ui["zone-ocr-run"].disabled || !ui["zone-ocr-model"].value;
    const recognitionLabel = ocr?.phase === "verifying" ? "verifying" : ocr?.status === "running" ? "recognizing" : "recognition_queued";
    setText(ui["zone-ocr-run"], jobText(waitingForOcr ? recognitionLabel : "recognize"));
    updateOcrComparison(comparison, zone, waitingForComparison, editLocked || zoneBusy || dirty);
    ui["text-save"].disabled = editLocked || Boolean(waitingForOcr) || !dirty;
    setText(ui["text-save"], saving === "text" ? "Guardando…" : "Guardar transcripción");
    ui["text-discard"].hidden = !dirty;
    ui["text-discard"].disabled = Boolean(saving);
    ui["use-ocr-result"].hidden = dirty || !comparableOcr || ocr.result.text === (zone?.text ?? "");
    ui["use-ocr-result"].disabled = editLocked || Boolean(waitingForOcr);
    ui["transcription-status"].dataset.status = dirty ? "attention" : ocr?.status === "failed" ? "error" : "neutral";
    const transcriptionStatus = waitingForOcr ? jobText(ocr?.phase === "verifying" ? "verification_running"
      : ocr?.status === "running" ? "recognition_running" : "recognition_waiting")
      : saving === "text" ? "Guardando la transcripción…" : dirty ? "Cambios sin guardar"
      : ocr?.status === "failed" ? ocr.error
      : comparableOcr && ocr.result.text !== (zone?.text ?? "") ? "El resultado del OCR está disponible."
      : comparableOcr ? "El OCR devolvió la misma transcripción."
      : zone?.text_source === "manual" ? "Transcripción guardada"
      : zone?.text ? "Transcripción reconocida" : "Podés transcribir ahora o hacer OCR al exportar.";
    const fallback = comparableOcr && ocr.result.fallback;
    setText(ui["transcription-status"], fallback && !waitingForOcr
      ? `${transcriptionStatus} · ${jobText("recognition_fallback", fallback)}` : transcriptionStatus);

    ui["export-open"].disabled = projectLocked || projectExporting;
    setText(ui["export-open"], projectExporting ? "Exportación en curso" : "Exportar .md");
    updateExportActivity();
  }

  function updateEditor(scrollToCurrent = false) {
    if (scrollToCurrent) updatePageList(true);
    updateZones();
    updateControls();
  }

  function setBox(node, box) {
    const [left, top, right, bottom] = box;
    node.style.left = `${left * 100}%`;
    node.style.top = `${top * 100}%`;
    node.style.width = `${(right - left) * 100}%`;
    node.style.height = `${(bottom - top) * 100}%`;
  }

  function updateZones() {
    const zones = state.page?.zones ?? [];
    if (!zones.some((zone) => zone.id === state.selected)) state.selected = null;
    ui["zone-count"].textContent = state.page ? String(zones.length) : "";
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
      const origin = zone.source === "manual" ? "Manual"
        : ["crop", "fallback"].includes(zone.source) ? "Revisar"
        : zone.source !== "example" && zone.confidence ? `${Math.round(zone.confidence * 100)} %` : "";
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
    ui["zone-ocr"].hidden = !state.options.ocr_kinds.includes(zone.kind);
  }

  function selectZone(id) {
    if (state.saving) return false;
    if (state.dirty && id !== state.selected) {
      return false;
    }
    state.selected = id;
    updateZones();
    applyOcrWhenReady();
    updateControls();
    return true;
  }

  function indexPage(page) {
    const project = state.project;
    const previous = project.index[page.number];
    project.reviewed += Number(page.approved) - Number(Boolean(previous?.approved));
    project.index[page.number] = {
      detected: page.detected, approved: page.approved, error: page.error,
      needs_review: page.needs_review, reviewable: Boolean(page.detected || page.zones.length),
    };
  }

  async function editPage(endpoint, values, afterSave) {
    if (state.saving) return;
    const id = state.project.id;
    const number = state.page.number;
    state.saving = endpoint;
    state.polling = false;
    updateControls();
    try {
      const page = await send(`${pageUrl()}/${endpoint}`, "PUT", { revision: state.page.revision, ...values });
      if (state.project?.id !== id || state.page?.number !== number) return;
      state.page = page;
      indexPage(page);
      afterSave?.(page);
      return page;
    } catch (error) {
      notice(error.message, true);
      if (error.status === 409 && state.project?.id === id && state.page?.number === number) {
        const latest = await api(pageUrl()).catch(() => null);
        if (!latest) return;
        if (state.dirty && !latest.zones.some((zone) => zone.id === state.selected)) {
          notice("La zona ya no existe. Podés copiar la transcripción o descartar los cambios.", true);
        } else {
          state.page = latest;
          indexPage(latest);
        }
      }
    } finally {
      state.saving = "";
      if (state.project?.id === id && state.page?.number === number) {
        updateEditor(true);
        refreshProject().catch((error) => notice(error.message, true));
      }
    }
  }

  function saveLayout(zones, selectNew = false) {
    const values = zones.map(({ id, kind, box }) => ({ id, kind, box }));
    editPage("layout", { zones: values }, (page) => {
      if (selectNew) {
        const existingIds = new Set(values.map(({ id }) => id));
        state.selected = page.zones.find(({ id }) => !existingIds.has(id))?.id;
      }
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
    if (!state.selected || ui["zone-delete"].disabled || state.gesture) return;
    saveLayout(state.page.zones.filter((zone) => zone.id !== state.selected));
  }

  listen(ui["zone-delete"], "click", deleteSelectedZone);
  listen(ui.editor, "keydown", (event) => {
    if (event.key === "Escape" && state.drawing && !state.gesture) {
      state.drawing = false;
      updateControls();
      return;
    }
    if (event.key !== "Delete" || event.repeat || event.altKey || event.ctrlKey || event.metaKey || event.shiftKey) return;
    if (!state.selected || event.target.closest("input, textarea, select, [contenteditable]")) return;
    event.preventDefault();
    deleteSelectedZone();
  });
  listen(ui["zone-text"], "input", () => {
    const zone = state.page.zones.find((entry) => entry.id === state.selected);
    const dirty = ui["zone-text"].value !== (zone?.text ?? "");
    if (dirty === state.dirty) return;
    setDirty(dirty);
    updateControls();
  });
  listen(ui["zone-ocr-language"], "change", updateControls);
  listen(ui["zone-ocr-model"], "change", updateControls);
  listen(ui["text-save"], "click", () => {
    editPage("text", { id: state.selected, text: ui["zone-text"].value }, () => setDirty(false));
  });
  listen(ui["text-discard"], "click", () => {
    setDirty(false);
    updateEditor();
    refreshProject().catch((error) => notice(error.message, true));
  });

  function isPendingTask(task) {
    return task?.status === "queued" || task?.status === "running";
  }

  function selectedOcrTask(kind = "recognize") {
    return state.page?.ocr_tasks.find((task) => task.kind === kind && task.zone_id === state.selected);
  }

  function zoneOcrComparison() {
    const comparison = selectedOcrTask("compare");
    const recognition = selectedOcrTask();
    const verification = recognition?.result?.verification;
    if (!verification || (comparison && comparison.id >= recognition.id)) return comparison;
    return { id: recognition.id, status: verification.error ? "failed" : "completed",
      result: verification.error ? null : { ...verification, zone: recognition.result.zone }, error: verification.error };
  }

  function ocrRequestKey() {
    return `${state.project.id}/${state.page.number}/${state.selected}`;
  }

  function ocrResultMatchesZone(task, zone) {
    const original = task?.result?.zone;
    return Boolean(original && zone && original.id === zone.id && original.kind === zone.kind &&
      (original.text ?? "") === (zone.text ?? "") && original.box.every((value, index) => value === zone.box[index]));
  }

  function updateOcrComparison(task, zone, waiting, locked) {
    const current = ocrResultMatchesZone(task, zone);
    const error = task?.status === "failed";
    ui["ocr-comparison"].hidden = !waiting && !error && !current;
    ui["ocr-comparison-results"].hidden = !current || waiting;
    ui["ocr-comparison-status"].dataset.status = error && !waiting ? "error" : "neutral";
    let status = "";
    if (waiting) {
      status = jobText(task?.status === "running" ? "comparison_running" : "comparison_queued");
    } else if (error) {
      status = task.error;
    } else if (current) {
      const { agreement, tesseract, ollama } = task.result;
      if (!tesseract && !ollama) status = jobText("comparison_empty");
      else status = jobText(agreement ? "comparison_match" : "comparison_mismatch");
    }
    setText(ui["ocr-comparison-status"], status || "");
    if (!current || waiting) return;

    const result = task.result;
    setText(ui["ocr-comparison-tesseract"], result.tesseract || jobText("empty_reading"));
    setText(ui["ocr-comparison-model"], `Ollama · ${result.model}`);
    setText(ui["ocr-comparison-ollama"], result.ollama || jobText("empty_reading"));
    ui["use-ollama-result"].hidden = !result.ollama || result.ollama === (zone.text ?? "");
    ui["use-ollama-result"].disabled = locked;
  }

  function useOcrResult(task, text = task?.result?.text) {
    const zone = state.page?.zones.find((entry) => entry.id === state.selected);
    if (!ocrResultMatchesZone(task, zone) || !text || text === (zone.text ?? "")) return;
    ui["zone-text"].value = text;
    setDirty(true);
  }

  function applyOcrWhenReady() {
    const task = selectedOcrTask();
    if (!task || isPendingTask(task) || state.dirty || state.saving || state.gesture || exportIsActive(state.project)) return;
    if (autoApplyOcr.delete(task.id) && task.result?.verification?.agreement !== false) useOcrResult(task);
  }

  listen(ui["use-ocr-result"], "click", () => {
    useOcrResult(selectedOcrTask());
    updateControls();
  });
  listen(ui["use-ollama-result"], "click", () => {
    const task = zoneOcrComparison();
    useOcrResult(task, task?.result?.ollama);
    updateControls();
  });

  async function startZoneOcr(kind) {
    const key = ocrRequestKey();
    const projectId = state.project.id;
    const { number, revision } = state.page;
    const zoneId = state.selected;
    const isCurrentPage = () => state.project?.id === projectId && state.page?.number === number;
    schedulingOcr.set(key, kind);
    state.polling = false;
    updateControls();
    try {
      const settings = { revision, id: zoneId, language: ui["zone-ocr-language"].value };
      if (kind === "compare") Object.assign(settings, { compare: true, model: ui["zone-ocr-model"].value });
      const task = await send(`${pageUrl(number, projectId)}/recognize`, "POST", settings);
      if (isCurrentPage()) {
        if (task.kind === "recognize" && state.selected === zoneId) autoApplyOcr.add(task.id);
        state.page.ocr_tasks = [task, ...state.page.ocr_tasks.filter((entry) => entry.zone_id !== zoneId || entry.kind !== kind)];
      }
    } catch (error) {
      if (isCurrentPage()) notice(error.message, true);
    } finally {
      schedulingOcr.delete(key);
      if (isCurrentPage()) {
        updateControls();
        refreshProject(true).catch((error) => notice(error.message, true));
      }
    }
  }
  listen(ui["zone-ocr-run"], "click", () => startZoneOcr("recognize"));
  listen(ui["zone-ocr-compare"], "click", () => startZoneOcr("compare"));
  listen(ui.approve, "click", async () => {
    const page = await editPage("review", { approved: !state.page.approved });
    if (page?.approved) await openNextPending(true);
  });

  listen(ui.draw, "click", () => {
    state.drawing = !state.drawing;
    updateControls();
  });

  function point(event) {
    const bounds = ui.overlay.getBoundingClientRect();
    const limit = (value) => Math.min(1, Math.max(0, value));
    return [limit((event.clientX - bounds.left) / bounds.width), limit((event.clientY - bounds.top) / bounds.height)];
  }

  listen(ui.overlay, "pointerdown", (event) => {
    if (event.button !== 0 || state.gesture || state.loadingPage || state.saving) return;
    const start = point(event);
    const target = event.target.closest("[data-zone]");
    if (state.drawing && !ui.draw.disabled) {
      const box = element("div", "zone");
      box.dataset.kind = "text";
      setBox(box, [...start, ...start]);
      ui.overlay.append(box);
      state.gesture = { mode: "draw", box, start, position: [...start, ...start] };
    } else if (target) {
      if (!selectZone(target.dataset.zone) || ui["zone-delete"].disabled) return;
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
    updateControls();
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
  listen(ui["page-filter"], "change", () => {
    updatePageList(true);
    updateControls();
  });
  listen(ui["page-input"], "change", (event) => showPage(Number(event.target.value)));
  listen(ui["prev-page"], "click", () => showPage(adjacentPage(-1)));
  listen(ui["next-page"], "click", () => showPage(adjacentPage(1)));
  listen(ui["next-pending"], "click", () => openNextPending());

  async function projectAction(endpoint, data, action, label) {
    if (state.projectTask) return;
    const id = state.project.id;
    state.projectTask = { id, action, label };
    state.polling = false;
    updateControls();
    try {
      const result = await send(`${projectUrl(id)}/${endpoint}`, "POST", data);
      if (state.project?.id !== id) return;
      state.project = { ...state.project, ...result };
      updatePageList();
    } catch (error) {
      if (state.project?.id === id) notice(error.message, true);
    } finally {
      state.projectTask = null;
      updateControls();
      refreshProject(true).catch((error) => notice(error.message, true));
    }
  }

  listen(ui.detect, "click", () => projectAction("detect", { scope: "page", page: state.page.number }, "page", "Agregando página a la cola…"));
  listen(ui["detect-book"], "click", () => {
    if (!state.page) return;
    const scope = state.project.detected === state.project.total ? "book" : "pending";
    projectAction("detect", { scope, page: state.page.number }, "batch", "Preparando la cola de detección…");
  });
  listen(ui.pause, "click", () => {
    const paused = state.project.mode === "paused";
    projectAction("queue", { action: paused ? "resume" : "pause" }, "queue", paused ? "Reanudando detección…" : "Pausando detección…");
  });
  listen(ui.cancel, "click", () => projectAction("queue", { action: "cancel" }, "queue", "Cancelando detección…"));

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
    const models = { "qwen3.5:4b": "Qwen 3.5 (4B)", "glm-ocr:q8_0": "GLM-OCR (Q8)" };
    ui["zone-ocr-model"].replaceChildren(...options.ollama_models.map((model) => createOption(model, models[model] || model)));
    for (const [id, name] of Object.entries(options.kinds)) {
      if (id === "ignore") continue;
      const label = element("label", "spectrum-Checkbox spectrum-Checkbox--emphasized");
      const checkbox = element("input", "spectrum-Checkbox-input");
      checkbox.type = "checkbox";
      checkbox.value = id;
      checkbox.checked = !options.ignored.includes(id);
      const box = element("span", "spectrum-Checkbox-box");
      box.setAttribute("aria-hidden", "true");
      box.append(element("span", "spectrum-Checkbox-checkmark"));
      label.append(checkbox, box, element("span", "spectrum-Checkbox-label", name));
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
    const project = state.project;
    const latest = project.exports[0];
    const completed = project.exports.find((task) => task.status === "completed");
    const blocked = state.dirty ? "Guardá o descartá el borrador para exportar."
      : schedulingExports.has(project.id) ? "Agregando exportación a la cola…" : "";
    const message = blocked || (latest ? exportTaskMessage(latest) : "");
    setText(ui["export-activity"], message);
    ui["export-activity"].dataset.status = blocked ? "attention" : jobColors[latest?.status] || "";
    ui["export-activity"].hidden = !message;
    ui["latest-download"].hidden = !completed;
    if (completed) {
      ui["latest-download"].href = exportDownloadUrl(completed.result);
      ui["latest-download"].download = completed.result.filename;
    }
    if (jobsDialog.open) renderExportJobs();
  }

  const jobColors = { queued: "queued", running: "busy", completed: "approved", failed: "error" };
  const jobLabels = jobMessages.statuses;
  const jobDate = new Intl.DateTimeFormat(document.documentElement.lang, { dateStyle: "medium", timeStyle: "short" });
  let renderedJobs = "";
  let previewRequest = 0;

  function exportIsActive(project) {
    return schedulingExports.has(project.id) || project.exports.some(isPendingTask);
  }

  function exportTaskMessage(task) {
    if (task.status === "failed") return task.error;
    if (task.status === "completed") {
      const fallback = task.result?.fallback;
      return fallback ? `${jobText("export_completed")} · ${jobText("export_fallback", fallback)}` : jobText("export_completed");
    }
    if (task.status === "queued") return jobText("export_queued");
    if (task.phase === "preparing") return jobText("export_prepared", task);
    if (task.phase === "verifying") return jobText("export_checking", task);
    if (task.phase !== "rendering") return jobText("export_preparing");
    return jobText("export_processed", task);
  }

  function exportDownloadUrl(result) {
    return `${projectUrl()}/exports/${result.key}/download`;
  }

  function renderExportJobs() {
    const { exports: jobs, id } = state.project;
    const renderKey = JSON.stringify([id, jobs]);
    if (renderKey === renderedJobs) return;
    renderedJobs = renderKey;
    const list = ui["export-jobs-list"];
    const focus = list.contains(document.activeElement) ? document.activeElement.dataset.job : null;
    const rows = jobs.map((task) => {
      const row = element("article", "job-row");
      const heading = element("div", "job-heading");
      const label = element("span", "state-label", jobLabels[task.status]);
      label.dataset.status = jobColors[task.status];
      heading.append(element("strong", "", task.result?.filename || `${task.total} ${task.total === 1 ? "página" : "páginas"} · Markdown`), label);
      const date = element("time", "small muted", jobDate.format(new Date(task.created_at)));
      date.dateTime = task.created_at;
      row.append(heading, date);
      if (task.status !== "completed") row.append(element("p", "hint", exportTaskMessage(task)));
      const verification = task.result?.verification;
      if (verification) row.append(element("p", "hint", jobText("export_report", verification)));
      const fallback = task.result?.fallback;
      if (fallback) row.append(element("p", "hint", `${jobText("export_fallback", fallback)}. ${fallback.reason}`));
      if (task.status === "running" && task.phase) {
        const progress = element("progress");
        progress.value = task.processed;
        progress.max = task.total;
        progress.setAttribute("aria-label", task.phase === "preparing" ? "Páginas preparadas" : "Páginas procesadas");
        row.append(progress);
      }
      if (task.result) {
        const actions = element("div", "actions");
        const preview = element("button", "spectrum-ActionButton spectrum-ActionButton--sizeM", "Vista previa");
        preview.dataset.job = task.id;
        const download = element("a", "spectrum-Button spectrum-Button--outline spectrum-Button--secondary", "Descargar .md");
        download.href = exportDownloadUrl(task.result);
        download.download = task.result.filename;
        download.dataset.job = `download-${task.id}`;
        actions.append(preview, download);
        row.append(actions);
      }
      return row;
    });
    list.replaceChildren(...rows);
    if (focus) list.querySelector(`[data-job="${focus}"]`)?.focus({ preventScroll: true });
    ui["export-jobs-empty"].hidden = jobs.length > 0;
  }

  function openExportJobs() {
    ui["export-result"].hidden = true;
    ui["export-preview-status"].hidden = true;
    renderExportJobs();
    jobsDialog.showModal();
  }

  function showExportResult(result) {
    ui["export-path"].textContent = result.path;
    ui["markdown-preview"].textContent = result.markdown;
    ui.download.href = exportDownloadUrl(result);
    ui.download.download = result.filename;
    ui["export-result"].hidden = false;
    ui["export-result"].scrollIntoView({ block: "nearest" });
  }

  listen(ui["export-jobs-open"], "click", openExportJobs);
  listen(ui["export-jobs-close"], "click", () => jobsDialog.close());
  listen(jobsDialog, "close", () => { previewRequest++; });
  listen(ui["export-jobs-list"], "click", async (event) => {
    const button = event.target.closest("button[data-job]");
    if (!button) return;
    const request = ++previewRequest;
    const status = ui["export-preview-status"];
    status.hidden = false;
    setText(status, "Cargando vista previa…");
    ui["export-result"].hidden = true;
    try {
      const task = await api(`${projectUrl()}/jobs/${button.dataset.job}`);
      if (request !== previewRequest) return;
      if (task.result) showExportResult(task.result);
      status.hidden = true;
    } catch (error) {
      if (request === previewRequest) setText(status, error.message);
    }
  });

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
    const hint = !pages ? "Elegí al menos una página válida para exportar."
      : !ui["ocr-language"].value ? "No hay un idioma de OCR disponible." : "";
    setText(ui["export-hint"], hint);
    ui["export-hint"].hidden = !hint;
    ui["export-run"].disabled = Boolean(hint) || exportIsActive(project);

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
    if (!state.project || ui["export-open"].disabled) return;
    if (exportScopeProject !== state.project.id) {
      ui["export-all"].checked = true;
      ui["export-range"].value = "";
      exportScopeProject = state.project.id;
    }
    ui["export-status"].hidden = true;
    updateExportDialog();
    exportDialog.showModal();
  }

  listen(ui["export-open"], "click", openExport);
  listen(ui["export-close"], "click", () => exportDialog.close());
  listen(ui["export-scope"], "change", updateExportDialog);
  listen(ui["export-range"], "input", updateExportDialog);
  listen(ui["ocr-language"], "change", updateExportDialog);
  listen(ui["export-form"], "submit", async (event) => {
    event.preventDefault();
    if (ui["export-run"].disabled) return;
    const id = state.project.id;
    const status = ui["export-status"];
    const ignored = Array.from(ui["export-categories"].querySelectorAll("input:not(:checked)"), (checkbox) => checkbox.value);
    const pages = exportPageNumbers(state.project.total);
    if (!pages) return;
    const { unreviewed } = pendingExportPages(state.project, pages);
    const settings = {
      language: ui["ocr-language"].value,
      ignored,
      verify_ocr: ui["verify-ocr"].checked,
      confirmed_unreviewed: unreviewed,
    };
    if (ui["export-selected"].checked) settings.page_numbers = pages;
    schedulingExports.add(id);
    status.hidden = true;
    ui["export-run"].disabled = true;
    updateControls();
    try {
      const task = await send(`${projectUrl(id)}/export`, "POST", settings);
      if (state.project?.id !== id) return;
      state.project.exports = [task, ...state.project.exports.filter((job) => job.id !== task.id)];
      if (exportDialog.open) {
        exportDialog.close();
        openExportJobs();
      }
    } catch (error) {
      if (state.project?.id === id) {
        status.dataset.status = "error";
        setText(status, error.message);
        status.hidden = false;
        if (!exportDialog.open) notice(error.message, true);
      }
    } finally {
      schedulingExports.delete(id);
      updateControls();
      if (state.project?.id === id) {
        updateExportDialog();
        refreshProject(true).catch((error) => notice(error.message, true));
      }
    }
  });
  async function initialize() {
    try {
      state.options = await api("/api/options");
      if (signal.aborted) return;
      exportOptions();
      ui["open-pdf-button"].disabled = ui["open-first-pdf"].disabled = false;
      listen(window, "hashchange", restoreRoute);
      await restoreRoute();
      if (signal.aborted) return;
      pollTimer = setInterval(() => {
        if (state.project && !document.hidden) refreshProject().catch(console.error);
        if (!state.project && !document.hidden && state.homeProjects.some((project) => project.mode === "running")) refreshHome().catch(console.error);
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
