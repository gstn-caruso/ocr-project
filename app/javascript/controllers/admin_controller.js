import { Controller } from "@hotwired/stimulus";

export default class extends Controller {
  static targets = ["filters", "dashboard", "message"];
  static values = { url: String, messages: Object };

  connect() {
    this.running = true;
    this.refresh();
    this.timer = setInterval(() => {
      if (!document.hidden && !this.mutating) this.refresh();
    }, 2500);
  }

  disconnect() {
    this.running = false;
    clearInterval(this.timer);
    this.request?.abort();
  }

  filter(event) {
    event.preventDefault();
    this.goToPage("1");
  }

  paginate(event) {
    event.preventDefault();
    this.goToPage(event.currentTarget.dataset.page);
  }

  goToPage(page) {
    this.filtersTarget.elements.page.value = page;
    const filters = new URLSearchParams(new FormData(this.filtersTarget));
    history.replaceState(null, "", `${location.pathname}?${filters}`);
    this.refresh();
  }

  async refresh() {
    this.request?.abort();
    const request = new AbortController();
    this.request = request;
    const filters = new URLSearchParams(new FormData(this.filtersTarget));
    try {
      const response = await fetch(`${this.urlValue}?${filters}`, { signal: request.signal, cache: "no-store" });
      if (!response.ok) throw new Error();
      const html = await response.text();
      if (!this.running || request.signal.aborted) return;
      const action = document.activeElement?.dataset.jobAction;
      const page = document.activeElement?.dataset.page;
      const expanded = [...this.dashboardTarget.querySelectorAll("details[open]")].map((detail) => detail.dataset.jobDetail);
      this.dashboardTarget.innerHTML = html;
      if (action) this.dashboardTarget.querySelector(`[data-job-action="${CSS.escape(action)}"]`)?.focus({ preventScroll: true });
      if (page) this.dashboardTarget.querySelector(`[data-page="${CSS.escape(page)}"]`)?.focus({ preventScroll: true });
      for (const job of expanded) {
        const detail = this.dashboardTarget.querySelector(`[data-job-detail="${CSS.escape(job)}"]`);
        if (detail) detail.open = true;
      }
      const date = new Intl.DateTimeFormat(document.documentElement.lang, { dateStyle: "short", timeStyle: "short" });
      for (const element of this.dashboardTarget.querySelectorAll("time")) {
        element.textContent = date.format(new Date(element.dateTime));
      }
      if (this.messageTarget.dataset.status === "refresh") this.messageTarget.hidden = true;
    } catch (error) {
      if (this.running && !request.signal.aborted) this.message(this.messagesValue.refresh_failed, "refresh");
    }
  }

  async control(event) {
    if (!event.submitter?.dataset.jobAction) return;
    event.preventDefault();
    if (this.mutating) return;
    this.mutating = true;
    this.request?.abort();
    for (const button of event.target.querySelectorAll("button")) button.disabled = true;
    try {
      const response = await fetch(event.target.getAttribute("action"), {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]').content,
        },
        body: JSON.stringify({ action: event.submitter.value }),
      });
      if (!response.ok) {
        const { error } = await response.json().catch(() => ({}));
        throw new Error(error || this.messagesValue.action_failed);
      }
      this.messageTarget.hidden = true;
    } catch (error) {
      this.message(error.message || this.messagesValue.action_failed, "action");
    } finally {
      this.mutating = false;
      for (const button of event.target.querySelectorAll("button")) button.disabled = false;
      if (this.running) await this.refresh();
    }
  }

  message(text, status) {
    this.messageTarget.textContent = text;
    this.messageTarget.dataset.status = status;
    this.messageTarget.hidden = false;
  }
}
