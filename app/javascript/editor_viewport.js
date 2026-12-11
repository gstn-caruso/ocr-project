export function resizePanels(workspace, handles, signal) {
  const desktop = matchMedia("(min-width: 761px)");
  const storageKey = "mesa-ocr-panel-widths";
  const minimum = [148, 240];
  const maximum = [420, 560];
  const properties = ["--pages-width", "--inspector-width"];
  const widths = [0, 0];
  let preferred = [];
  let drag;
  try {
    const saved = JSON.parse(localStorage.getItem(storageKey));
    if (Array.isArray(saved)) preferred = saved;
  } catch {
    // The layout remains adjustable when browser storage is unavailable.
  }

  const clamp = (value, low, high) => Math.min(high, Math.max(low, value));
  const defaults = () => [clamp(workspace.clientWidth * .15, 168, 212),
    clamp(workspace.clientWidth * .23, 268, 324)].map(Math.round);
  function availableWidth() {
    const grid = getComputedStyle(workspace);
    // Keep room for the preview as well as for both separators.
    return workspace.clientWidth - parseFloat(grid.getPropertyValue("--viewer-min-width"))
      - 2 * parseFloat(grid.getPropertyValue("--separator-width"));
  }

  function applyWidths() {
    if (!desktop.matches || !workspace.clientWidth) return;
    const available = availableWidth();
    const desired = defaults().map((value, index) =>
      clamp(Number.isFinite(preferred[index]) ? preferred[index] : value, minimum[index], maximum[index]));
    const spaceToShare = available - minimum[0] - minimum[1];
    const extra = desired[0] + desired[1] - minimum[0] - minimum[1];
    const ratio = extra > spaceToShare ? spaceToShare / extra : 1;
    desired.forEach((value, index) => {
      widths[index] = Math.floor(minimum[index] + (value - minimum[index]) * ratio);
      workspace.style.setProperty(properties[index], `${widths[index]}px`);
    });
    handles.forEach((handle, index) => {
      handle.setAttribute("aria-valuemin", minimum[index]);
      handle.setAttribute("aria-valuemax", Math.min(maximum[index], available - widths[1 - index]));
      handle.setAttribute("aria-valuenow", widths[index]);
      handle.setAttribute("aria-valuetext", `${widths[index]} píxeles`);
    });
  }

  function resize(index, width) {
    const other = 1 - index;
    const limit = Math.min(maximum[index], availableWidth() - widths[other]);
    const wanted = clamp(Math.round(width), minimum[index], limit);
    // Match the visible width of the other panel when space is constrained.
    if ((preferred[other] ?? defaults()[other]) + wanted > availableWidth()) preferred[other] = widths[other];
    preferred[index] = wanted;
    applyWidths();
  }

  function save() {
    try {
      localStorage.setItem(storageKey, JSON.stringify(preferred));
    } catch {
      // The current widths still apply for this session.
    }
  }

  const observer = new ResizeObserver(applyWidths);
  observer.observe(workspace);
  signal.addEventListener("abort", () => observer.disconnect(), { once: true });
  handles.forEach((handle, index) => {
    const direction = index === 0 ? 1 : -1;
    handle.addEventListener("pointerdown", (event) => {
      if (event.button !== 0) return;
      drag = { handle, id: event.pointerId, start: event.clientX, width: widths[index] };
      handle.setPointerCapture(event.pointerId);
      handle.focus({ preventScroll: true });
      workspace.classList.add("resizing");
    }, { signal });
    handle.addEventListener("pointermove", (event) => {
      if (drag?.handle !== handle || drag.id !== event.pointerId) return;
      resize(index, drag.width + direction * (event.clientX - drag.start));
    }, { signal });
    handle.addEventListener("lostpointercapture", () => {
      if (drag?.handle !== handle) return;
      drag = null;
      workspace.classList.remove("resizing");
      save();
    }, { signal });
    handle.addEventListener("keydown", (event) => {
      const step = event.shiftKey ? 32 : 8;
      const sizes = { ArrowLeft: widths[index] - direction * step, ArrowRight: widths[index] + direction * step,
        Home: minimum[index], End: maximum[index], Enter: defaults()[index] };
      if (!Object.hasOwn(sizes, event.key)) return;
      event.preventDefault();
      resize(index, sizes[event.key]);
      save();
    }, { signal });
    handle.addEventListener("dblclick", () => {
      resize(index, defaults()[index]);
      save();
    }, { signal });
  });
}

export function pdfPreview(ui, signal, onChange) {
  const spread = ui["page-spread"];
  const overlay = ui.overlay;
  const slots = Array.from(spread.children, (view) => ({
    view,
    paper: view.querySelector(".paper"),
    image: view.querySelector("img"),
    label: view.querySelector(".preview-page-label"),
    feedback: view.querySelector(".preview-page-feedback"),
    status: view.querySelector(".preview-page-status"),
    retry: view.querySelector(".preview-retry"),
  }));
  let active;
  let companionNumber;

  function setStatus(slot, status) {
    slot.view.dataset.status = status;
    slot.image.hidden = status !== "ready";
    slot.feedback.hidden = status === "ready";
    slot.retry.hidden = status !== "error";
    slot.status.textContent = status === "error" ? "No se pudo mostrar la página." : status === "loading" ? "Cargando página…" : "";
  }

  function load(slot) {
    const request = Symbol();
    slot.request = request;
    setStatus(slot, "loading");
    slot.image.src = slot.url;
    function finish(status) {
      if (slot.request !== request || signal.aborted) return;
      setStatus(slot, status);
      onChange();
    }
    slot.image.decode().then(() => finish("ready"), () => finish("error"));
  }

  function clear(slot) {
    slot.view.hidden = true;
    if (!slot.url) return;
    slot.request = null;
    slot.url = null;
    slot.view.removeAttribute("data-preview-number");
    slot.image.removeAttribute("src");
  }

  slots.forEach((slot) => {
    slot.retry.addEventListener("click", (event) => {
      event.stopPropagation();
      load(slot);
      onChange();
    }, { signal });
  });

  return {
    show(numbers, activeNumber, urlFor, doublePage) {
      spread.classList.toggle("two-pages", doublePage);
      companionNumber = numbers.find((number) => number !== activeNumber);
      let changed = false;
      slots.forEach((slot, index) => {
        const number = numbers[index];
        if (!number) {
          changed ||= !slot.view.hidden;
          clear(slot);
          return;
        }
        slot.view.hidden = false;
        slot.view.dataset.previewNumber = number;
        const selected = number === activeNumber;
        slot.view.dataset.active = selected;
        slot.label.toggleAttribute("hidden", !doublePage);
        slot.label.textContent = selected ? `Página ${number} · En edición` : `Página ${number}`;
        slot.label.title = selected ? "" : `Editar página ${number}`;
        if (selected) {
          active = slot;
          slot.label.setAttribute("aria-current", "page");
        } else slot.label.removeAttribute("aria-current");
        const layer = selected ? overlay : ui["companion-overlay"];
        if (layer.parentElement !== slot.paper) slot.paper.append(layer);
        const url = urlFor(number);
        if (slot.url === url) return;
        changed = true;
        slot.url = url;
        slot.image.alt = `Página ${number} del PDF`;
        load(slot);
      });
      return changed;
    },
    reset() {
      active = null;
      companionNumber = undefined;
      slots.forEach(clear);
      spread.hidden = true;
    },
    setNavigationLocked(locked) {
      spread.toggleAttribute("data-navigation-locked", locked);
      slots.forEach((slot) => { slot.label.disabled = locked && slot !== active; });
    },
    revealActive() {
      if (!active) return;
      const canvas = ui["canvas-scroll"];
      const visible = canvas.getBoundingClientRect();
      const page = active.paper.getBoundingClientRect();
      if (page.left >= visible.right || page.right <= visible.left) {
        const padding = parseFloat(getComputedStyle(canvas).paddingLeft);
        canvas.scrollBy(page.left - visible.left - padding, 0);
      }
    },
    get pages() { return slots.filter((slot) => !slot.view.hidden); },
    get companionNumber() { return companionNumber; },
    get activeReady() { return active?.view.dataset.status === "ready"; },
    get anyReady() { return this.pages.some((slot) => slot.view.dataset.status === "ready"); },
  };
}

export function previewZoom(ui, preview, signal) {
  const canvas = ui["canvas-scroll"];
  const spread = ui["page-spread"];
  const menu = ui.zoom;
  const smaller = ui["zoom-out"];
  const larger = ui["zoom-in"];
  const custom = ui["custom-zoom"];
  const minimum = 25;
  const maximum = 250;
  const presets = [25, 50, 75, 100, 125, 150, 200, 250];
  let mode = "page";
  let percent = 100;
  let enabled = false;

  function update(anchor) {
    const pages = preview.pages;
    if (spread.hidden || !pages.length || !canvas.clientWidth || !canvas.clientHeight) return;

    const ready = pages.find((slot) => slot.view.dataset.status === "ready");
    const dimensions = pages.map(({ image, view }) => view.dataset.status === "ready"
      ? [image.naturalWidth, image.naturalHeight] : [ready?.image.naturalWidth ?? 1024, ready?.image.naturalHeight ?? 1450]);
    const totalWidth = dimensions.reduce((width, [pageWidth]) => width + pageWidth, 0);
    const maxHeight = Math.max(...dimensions.map(([, height]) => height));
    const padding = getComputedStyle(canvas);
    const layout = getComputedStyle(spread);
    const gap = parseFloat(layout.columnGap) * (pages.length - 1);
    const caption = pages[0].label.hidden ? 0 : pages[0].label.offsetHeight + parseFloat(layout.getPropertyValue("--caption-gap"));
    const availableWidth = canvas.clientWidth - parseFloat(padding.paddingLeft) - parseFloat(padding.paddingRight) - gap;
    const availableHeight = canvas.clientHeight - parseFloat(padding.paddingTop) - parseFloat(padding.paddingBottom) - caption;
    const fitWidth = Math.max(1, availableWidth) / totalWidth;
    const fitPage = Math.min(fitWidth, Math.max(1, availableHeight) / maxHeight);
    const scale = mode === "page" ? fitPage : mode === "width" ? fitWidth : mode / 100;
    percent = Math.max(1, Math.round(scale * 100));
    const anchored = anchor && (pages.find(({ paper }) => anchor.x <= paper.getBoundingClientRect().right) ?? pages.at(-1));
    const before = anchored?.paper.getBoundingClientRect();
    pages.forEach(({ view, paper }, index) => {
      const [width, height] = dimensions[index];
      view.style.width = `${Math.max(1, Math.floor(width * scale))}px`;
      paper.style.aspectRatio = `${width} / ${height}`;
    });
    if (before?.width && before.height) {
      const after = anchored.paper.getBoundingClientRect();
      const x = (anchor.x - before.left) / before.width;
      const y = (anchor.y - before.top) / before.height;
      canvas.scrollBy(after.left + x * after.width - anchor.x, after.top + y * after.height - anchor.y);
    }
    const fitLabel = pages.length > 1 ? "Ajustar par" : "Ajustar página";
    menu.options[0].textContent = `${fitLabel} · ${Math.max(1, Math.round(fitPage * 100))} %`;
    menu.options[1].textContent = `Ajustar ancho · ${Math.max(1, Math.round(fitWidth * 100))} %`;
    custom.hidden = typeof mode !== "number" || presets.includes(mode);
    custom.textContent = `${percent} %`;
    menu.value = custom.hidden ? String(mode) : "custom";
    setEnabled(enabled);
  }

  function setEnabled(value) {
    enabled = value;
    menu.disabled = !value;
    smaller.disabled = !value || percent <= minimum;
    larger.disabled = !value || percent >= maximum;
  }

  function center() {
    const bounds = canvas.getBoundingClientRect();
    return { x: bounds.left + canvas.clientWidth / 2, y: bounds.top + canvas.clientHeight / 2 };
  }

  function changePercent(target, anchor) {
    const next = Math.min(maximum, Math.max(minimum, Math.round(target)));
    if (next === percent) return;
    mode = next;
    update(anchor);
  }

  menu.addEventListener("change", () => {
    mode = ["page", "width"].includes(menu.value) ? menu.value : Number(menu.value);
    update(center());
  }, { signal });
  smaller.addEventListener("click", () => changePercent(presets.findLast((value) => value < percent) ?? minimum, center()), { signal });
  larger.addEventListener("click", () => changePercent(presets.find((value) => value > percent) ?? maximum, center()), { signal });
  canvas.addEventListener("wheel", (event) => {
    if (!enabled) return;
    if (event.shiftKey) {
      event.preventDefault();
      const delta = event.deltaY || event.deltaX;
      const step = event.deltaMode === 1 ? 16 : event.deltaMode === 2 ? canvas.clientHeight : 1;
      canvas.scrollBy(0, delta * step);
      return;
    }
    if (!event.deltaY) return;
    event.preventDefault();
    if ((event.deltaY > 0 && percent <= minimum) || (event.deltaY < 0 && percent >= maximum)) return;
    const step = event.deltaMode === 1 ? 16 : event.deltaMode === 2 ? 240 : 1;
    const factor = 2 ** (-event.deltaY * step / 400);
    const change = event.deltaY > 0 ? Math.min(percent - 1, percent * factor) : Math.max(percent + 1, percent * factor);
    changePercent(change, { x: event.clientX, y: event.clientY });
  }, { passive: false, signal });

  const observer = new ResizeObserver(() => update());
  observer.observe(canvas);
  signal.addEventListener("abort", () => observer.disconnect(), { once: true });
  return { update, setEnabled };
}
