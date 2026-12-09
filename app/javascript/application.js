import { Application } from "@hotwired/stimulus";
import AdminController from "controllers/admin_controller";
import EditorController from "controllers/editor_controller";
import InstallController from "controllers/install_controller";

const application = Application.start();
application.register("admin", AdminController);
application.register("editor", EditorController);
application.register("install", InstallController);
