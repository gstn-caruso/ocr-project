module Api
  class PagesController < BaseController
    def show
      project.focus_page(number) if params[:focus] == "1"
      render json: page.details
    end

    def image
      expires_in 1.day, public: false
      send_data OCR::ProjectFiles.new(project).page_image(number), type: "image/png", disposition: "inline"
    end

    def layout
      render json: page.save_layout(payload.fetch("revision"), payload.fetch("zones")).details
    end

    def review
      render json: page.review(payload.fetch("revision"), payload.fetch("approved") == true).details
    end

    def approve_all
      approved = project.approve_pending_pages(
        unreviewed_count: payload.fetch("unreviewed"), reviewable_count: payload.fetch("reviewable")
      )
      render json: { approved: approved }
    end

    def text
      render json: page.save_text(payload.fetch("revision"), payload.fetch("id"), payload.fetch("text")).details
    end

    def recognize
      language = payload.fetch("language")
      kind = payload["compare"] == true ? "compare" : "recognize"
      settings = { language: language, verify_ocr: payload["verify_ocr"] == true }
      if kind == "compare"
        model = payload.fetch("model", OCR::Ollama::DEFAULT_MODEL)
        raise OCR::Error, "Elegí un modelo de Ollama de la lista." unless OCR::Ollama.models.include?(model)

        settings[:model] = model
      end
      task = project.with_lock do
        zone = page.recognition_zone(payload.fetch("revision"), payload.fetch("id"), language)
        active = project.ocr_tasks.pending.find_by(kind: kind, page_number: number, zone_id: zone.fetch("id"))
        active || project.ocr_tasks.create!(kind: kind, page_number: number, zone_id: zone.fetch("id"),
          settings: settings.merge(zone: zone))
      end
      task.enqueue if task.previously_new_record?
      render json: task.summary, status: :accepted
    end

    private

    def page
      project.page_at(number)
    end

    def number
      params[:id].to_i
    end
  end
end
