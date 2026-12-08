require "digest"

module OCR
  class ProjectImport
    def self.from_pdf(file, original_filename)
      filename = File.basename(original_filename.to_s)
      name = filename.sub(/\.pdf\z/i, "").strip.presence || "Documento"
      new(file, filename).call(name: name)
    end

    def initialize(file, filename)
      @file = file
      @filename = filename
    end

    def call(legacy: nil, **attributes)
      unless @file.read(1024).to_s.include?("%PDF-")
        raise Error, "Elegí un archivo PDF válido."
      end

      fingerprint = Digest::SHA256.file(@file.path).hexdigest
      if legacy && legacy.fetch("id") != fingerprint
        raise Error, "La huella del PDF no coincide con la del proyecto."
      end

      lock = ProjectFiles.lock(fingerprint)
      lock.flock(File::LOCK_EX)
      existing = Project.find_by(fingerprint: fingerprint)
      return existing if existing

      metadata = legacy ? legacy_attributes(legacy) : attributes.merge(total: PDF.new(@file.path).page_count)
      @file.rewind
      blob = ActiveStorage::Blob.create_and_upload!(
        io: @file, filename: @filename.presence || "Documento.pdf", content_type: "application/pdf", identify: false
      )
      begin
        Project.transaction do
          project = Project.create!(fingerprint: fingerprint, **metadata)
          project.source_pdf.attach(blob)
          import_pages(project, legacy) if legacy
          project
        end
      rescue StandardError
        blob.purge
        raise
      end
    ensure
      lock&.close
    end

    private

    def legacy_attributes(state)
      updated_at = Time.iso8601(state.fetch("updated_at"))
      {
        name: state.fetch("name"), total: state.fetch("total"), last_page: state.fetch("last_page"),
        mode: state.fetch("mode"), detection_queue: state.fetch("queue"),
        detection_generation: state.fetch("generation"), detection_priority_at: updated_at,
        created_at: updated_at, updated_at: updated_at
      }
    end

    def import_pages(project, state)
      entries = state.fetch("pages").map do |number, page|
        {
          number: number.to_i, zones: page.fetch("zones"), deleted_boxes: page.fetch("deleted"),
          revision: page.fetch("revision"), detected: page.fetch("detected"), approved: page.fetch("approved"),
          error: page["error"], manual_order: page.fetch("manual_order", false)
        }
      end
      examples = state.fetch("examples", {}).map { |number, zones| { number: number.to_i, zones: zones } }
      project.pages.insert_all!(entries) if entries.any?
      project.page_examples.insert_all!(examples) if examples.any?
    end
  end
end
