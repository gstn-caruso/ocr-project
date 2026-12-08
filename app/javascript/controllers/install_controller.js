import { Controller } from "@hotwired/stimulus";

export default class extends Controller {
  static targets = ["button"];
  static values = { workerUrl: String };

  connect() {
    if ("serviceWorker" in navigator) {
      navigator.serviceWorker.register(this.workerUrlValue).catch(console.error);
    }
  }

  offer(event) {
    event.preventDefault();
    this.installPrompt = event;
    this.buttonTarget.hidden = false;
  }

  async install() {
    if (!this.installPrompt) return;
    const prompt = this.installPrompt;
    this.done();
    await prompt.prompt();
  }

  done() {
    this.installPrompt = null;
    this.buttonTarget.hidden = true;
  }
}
