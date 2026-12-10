require "tmpdir"
require "zip"

module OCR
  class Markdown
    DEFAULT_IGNORED = %w[header footer number ignore].freeze
    VISUAL = %w[figure formula].freeze
    DPI = PDF::OCR_DPI

    def initialize(project, language:, ignored:, engine: "ollama", model: Ollama::DEFAULT_MODEL, verify_ocr: false)
      @project = project
      @ignored = ignored | ["ignore"]
      @recognition = Recognition.new(language: language, engine: engine, model: model)
      @fallback = { "count" => 0 }
      if verify_ocr
        @report = { "checked" => 0, "differences" => 0, "unavailable" => 0, "pages_with_differences" => [], "samples" => [] }
      end
    end

    def export(destination:, confirmed_unreviewed:, page_numbers:, prepared:, &progress)
      files = ProjectFiles.new(@project)
      files.with_export_lock do
        prepare_pages(page_numbers, confirmed_unreviewed, &progress) unless prepared
        progress&.call("rendering", 0)
        name = document_name(@project.name)
        FileUtils.mkdir_p(destination.dirname)
        Dir.mktmpdir(".export-", destination.dirname) do |temporary|
          staging = Pathname.new(temporary)
          directory = staging.join(name)
          directory.mkdir
          contents = render_document(page_numbers, directory, &progress)
          directory.join("#{name}.md").write(contents)

          progress&.call("packaging", page_numbers.size)
          archive = staging.join(".archive.zip")
          Zip::File.open(archive.to_s, create: true) do |zip|
            directory.glob("**/*").select(&:file?).each do |file|
              entry = Zip::Entry.new(archive.to_s, file.relative_path_from(staging).to_s)
              entry.gp_flags |= Zip::Entry::EFS
              zip.add(entry, file.to_s)
            end
          end
          archive.rename(destination)
        end
        result = { "filename" => "#{name}.zip", "pages" => page_numbers.size }
        result["fallback"] = @fallback if @fallback.fetch("count").positive?
        result["verification"] = @report if @report
        result
      end
    end

    private

    def render_document(pages, directory, &progress)
      sections = @project.with_pdf do |pdf|
        pages.each_with_index.map do |number, index|
          checking_page = false
          section = render_page(number, directory, pdf) do
            progress&.call("verifying", index) unless checking_page
            checking_page = true
          end
          progress&.call("rendering", index + 1)
          section
        end
      end

      sections.reject(&:empty?).join("\n\n").rstrip + "\n"
    end

    def prepare_pages(page_numbers, confirmed_unreviewed, &progress)
      @project.check_unreviewed_count!(confirmed_unreviewed, page_numbers: page_numbers)
      missing = @project.missing_layout_pages(page_numbers)
      prepared = page_numbers.size - missing.size
      progress&.call("preparing", prepared)
      missing.each do |number|
        Detection.with_lock do
          next if @project.page_at(number).reviewable?

          proposals = Detection.detect_page(@project, number)
          @project.finish_missing_layout(number, proposals)
        end
        prepared += 1
        progress&.call("preparing", prepared)
      end
      @project.class.transaction do
        @project.approve_pending_pages(unreviewed_count: confirmed_unreviewed,
          reviewable_count: confirmed_unreviewed, page_numbers: page_numbers)
        progress&.call("rendering", 0)
      end
    end

    def document_name(title)
      clean = title.gsub(/[^\p{Alnum}\p{M} ._()-]/, "_").strip[0, 100].byteslice(0, 200).scrub("")
      clean.gsub(/\A[ .]+|[ .]+\z/, "").presence || "Documento"
    end

    def render_page(number, directory, pdf)
      page = @project.page_at(number)
      raise Conflict, "La página #{number} cambió. Revisala antes de exportar." unless page.approved?

      image = nil
      sections = page.zones.each_with_index.filter_map do |zone, index|
        kind = zone.fetch("kind")
        next if @ignored.include?(kind)

        image ||= pdf.render(number, dpi: DPI)
        crop = PDF.crop(image, zone.fetch("box"))
        next visual(kind, number, index, crop, directory) if VISUAL.include?(kind)

        result = @recognition.recognize(crop, code: kind == "code", verify: @report.present?) { yield }
        if (fallback = result["fallback"])
          @fallback["count"] += 1
          @fallback["reason"] ||= fallback.fetch("reason")
        end
        record_verification(number, result.fetch("verification")) if @report
        text = result.fetch("text")
        page.record_export_text(zone, text)
        format_text(kind, text)
      end
      sections.join("\n\n")
    end

    def record_verification(number, result)
      if result["error"]
        @report["unavailable"] += 1
        @report["error"] ||= result.fetch("error")
      else
        @report["checked"] += 1
        if !result["agreement"] && (result["tesseract"].present? || result["ollama"].present?)
          @report["differences"] += 1
          @report["pages_with_differences"] |= [number]
          if @report["samples"].length < 12
            @report["samples"] << { "page" => number, "tesseract" => result.fetch("tesseract").slice(0, 1600),
              "ollama" => result.fetch("ollama").slice(0, 1600) }
          end
        end
      end
    end

    def visual(kind, number, index, crop, directory)
      assets = directory.join("assets")
      FileUtils.mkdir_p(assets)
      name = format("pagina-%04d-zona-%02d.png", number, index + 1)
      assets.join(name).binwrite(crop)
      "![#{KINDS.fetch(kind)} de la página #{number}](assets/#{name})"
    end

    def format_text(kind, text)
      return if text.strip.empty?

      case kind
      when "title"
        "# #{text.split.join(' ')}"
      when "code"
        fenced(text, "text")
      when "table"
        markdown_table(text) || fenced(text, "text")
      when "caption"
        "*#{text.split.join(' ')}*"
      else
        text.strip.split(/\n[ \t]*\n/).map do |paragraph|
          paragraph.gsub(/(?<=\p{L})-[ \t]*\n[ \t]*(?=\p{Ll})/, "-").split.join(" ")
        end.join("\n\n")
      end
    end

    def fenced(text, language)
      length = [3, text.scan(/`+/).map(&:length).max.to_i + 1].max
      fence = "`" * length
      "#{fence}#{language}\n#{text.rstrip}\n#{fence}"
    end

    def markdown_table(text)
      rows = text.lines.reject { |line| line.strip.empty? }.map do |line|
        line.strip.split(/ {2,}|\t+/).map { |cell| cell.gsub("|") { "\\|" } }
      end
      return if rows.size < 2 || rows.first.size < 2 || rows.any? { |row| row.size != rows.first.size }

      rows.insert(1, Array.new(rows.first.size, "---"))
      rows.map { |row| "| #{row.join(' | ')} |" }.join("\n")
    end
  end
end
