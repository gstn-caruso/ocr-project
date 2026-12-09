require "tmpdir"

module OCR
  class Markdown
    DEFAULT_IGNORED = %w[header footer number ignore].freeze
    VISUAL = %w[figure formula].freeze
    DPI = PDF::OCR_DPI

    def initialize(project, language:, ignored:, force_ocr: false)
      @project = project
      @language = language
      @ignored = ignored | ["ignore"]
      @force_ocr = force_ocr
      @settings = { "language" => language, "dpi" => DPI, "force_ocr" => force_ocr }
    end

    def export(confirmed_unreviewed: nil, page_numbers: nil)
      files = ProjectFiles.new(@project)
      files.with_export_lock do
        pages = if page_numbers || !confirmed_unreviewed.nil?
          selection = page_numbers || (1..@project.total)
          prepare_pages(selection, confirmed_unreviewed || 0)
          selection
        else
          @project.pages.where(approved: true).order(:number).pluck(:number)
        end
        raise Error, "Aprobá al menos una página antes de exportar." if pages.size.zero?

        name = filename(@project.name)
        key = "#{Time.now.utc.strftime('%Y%m%d-%H%M%S')}-#{SecureRandom.hex(3)}"
        root = files.exports
        FileUtils.mkdir_p(root)
        Dir.mktmpdir(".export-", root) do |temporary|
          staging = File.join(temporary, "output")
          FileUtils.mkdir(staging)
          sections = @project.with_pdf do |pdf|
            pages.map { |number| render_page(number, staging, pdf) }
          end
          md = sections.reject(&:empty?).join("\n\n").rstrip + "\n"
          File.write(File.join(staging, name), md)
          destination = File.join(root, key)
          File.rename(staging, destination)
          { "key" => key, "filename" => name, "path" => File.join(destination, name),
            "markdown" => md, "pages" => pages.size }
        end
      end
    end

    private

    def prepare_pages(page_numbers, confirmed_unreviewed)
      @project.check_unreviewed_count!(confirmed_unreviewed, page_numbers: page_numbers)
      @project.missing_layout_pages(page_numbers).each do |number|
        Detection.with_lock do
          next if @project.page_at(number).reviewable?

          proposals = Detection.detect_page(@project, number)
          @project.finish_missing_layout(number, proposals)
        end
      end
      @project.approve_pending_pages(unreviewed_count: confirmed_unreviewed,
        reviewable_count: confirmed_unreviewed, page_numbers: page_numbers)
    end

    def filename(title)
      clean = title.gsub(/[^\p{Alnum}\p{M} ._()-]/, "_").strip[0, 100]
      "#{clean.empty? ? 'Documento' : clean}.md"
    end

    def render_page(number, staging, pdf)
      page = @project.page_at(number)
      raise Conflict, "La página #{number} cambió. Revisala antes de exportar." unless page.approved?

      image = nil
      sections = page.zones.each_with_index.filter_map do |zone, index|
        kind = zone.fetch("kind")
        next if @ignored.include?(kind)

        if VISUAL.include?(kind)
          image ||= pdf.render(number, dpi: DPI)
          visual(zone, number, index, image, staging)
        else
          text = zone["text"]
          unless zone["text_source"] == "manual" || zone["text_settings"] == @settings
            image ||= pdf.render(number, dpi: DPI)
            text, source = pdf.text(number, zone, image, language: @language,
              dpi: DPI, force_ocr: @force_ocr)
            text = page.cache_text(zone, text, source, @settings)
          end
          format_text(kind, text.to_s)
        end
      end
      sections.join("\n\n")
    end

    def visual(zone, number, index, image, staging)
      assets = File.join(staging, "assets")
      FileUtils.mkdir_p(assets)
      name = format("pagina-%04d-zona-%02d.png", number, index + 1)
      File.binwrite(File.join(assets, name), PDF.crop(image, zone.fetch("box")))
      alt = zone["text"].to_s.strip.gsub(/[\[\]\n]/, " ")
      alt = "#{KINDS.fetch(zone.fetch('kind'))} de la página #{number}" if alt.empty?
      "![#{alt}](assets/#{name})"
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
