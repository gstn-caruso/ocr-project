import { Application } from "@hotwired/stimulus";
import EditorController from "controllers/editor_controller";
import InstallController from "controllers/install_controller";

const application = Application.start();
application.register("editor", EditorController);
application.register("install", InstallController);
