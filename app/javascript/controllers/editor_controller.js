import { Controller } from "@hotwired/stimulus";
import { startEditor } from "editor";

export default class extends Controller {
  connect() {
    this.stopEditor = startEditor(this.element);
  }

  disconnect() {
    this.stopEditor?.();
  }
}
