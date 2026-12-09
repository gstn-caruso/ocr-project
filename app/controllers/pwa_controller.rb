class PwaController < ApplicationController
  skip_forgery_protection only: :service_worker

  def manifest
    render json: {
      id: root_path, start_url: root_path, scope: root_path,
      name: "Mesa OCR", short_name: "Mesa OCR", lang: "es-AR", version: MesaOcr::VERSION,
      description: "Editor local de PDF con zonas editables y exportación a Markdown.",
      display: "standalone", background_color: "#f6f7fb", theme_color: "#ffffff",
      icons: [
        { src: "/icons/mesa-ocr-192.png", sizes: "192x192", type: "image/png", purpose: "any" },
        { src: "/icons/mesa-ocr-512.png", sizes: "512x512", type: "image/png", purpose: "any maskable" }
      ]
    }, content_type: "application/manifest+json"
  end

  def service_worker
    no_store
    render :service_worker, formats: [:js]
  end

  def offline
    render layout: false
  end
end
