require "digest"
require "json"
require "securerandom"
require "time"
require "tmpdir"

module OCR
  class NotFound < Error; end
  class Conflict < Error; end

  class Project
    attr_reader :id, :pdf, :export_lock

    def initialize(directory)
      @directory = directory
      @state_file = File.join(directory, "project.json")
      @data = JSON.parse(File.read(@state_file))
      @id = @data.fetch("id")
      @pdf = PDF.new(File.join(directory, "source.pdf"))
      @lock = Mutex.new
      @export_lock = Mutex.new
    end

    def self.create(directory, id, name, pages)
      data = {
        "id" => id, "name" => name, "total" => pages, "last_page" => 1,
        "pages" => {}, "examples" => {}, "queue" => [], "mode" => "idle", "generation" => 0,
        "updated_at" => Time.now.utc.iso8601
      }
      File.write(File.join(directory, "project.json"), JSON.generate(data))
    end

    def summary
      @lock.synchronize do
        pages = @data.fetch("pages")
        @data.slice("id", "name", "total", "last_page", "mode", "updated_at").merge(
          "pending" => @data.fetch("queue").length,
          "detected" => pages.count { |_, page| page["detected"] },
          "reviewed" => pages.count { |_, page| page["approved"] },
          "errors" => pages.count { |_, page| page["error"] },
          "examples" => @data.fetch("examples", {}).length
        )
      end
    end

    def index
      @lock.synchronize do
        @data.fetch("pages").transform_values do |page|
          page.slice("detected", "approved", "error").merge("needs_review" => needs_review?(page))
        end
      end
    end

    def page(number, focus: false)
      @lock.synchronize do
        validate_page!(number)
        if focus && @data["last_page"] != number
          @data["last_page"] = number
          persist
        end
        describe_page(number)
      end
    end

    def page_image(number)
      image = File.join(@directory, "views", "#{number}.png")
      @lock.synchronize do
        validate_page!(number)
        return File.binread(image) if File.file?(image)
      end

      contents = @pdf.render(number)
      @lock.synchronize do
        validate_page!(number)
        FileUtils.mkdir_p(File.dirname(image))
        write_atomic(image, contents)
      end
      contents
    end

    def detach(destination)
      @lock.synchronize do
        File.rename(@directory, destination)
        @removed = true
        @data["generation"] += 1
      end
    end

    def queue(scope, current)
      @lock.synchronize do
        validate_page!(current)
        numbers = case scope
        when "page" then [current]
        when "pending"
          (1..@data.fetch("total")).reject { |number| read_page(number)["detected"] }
        when "book" then (1..@data.fetch("total")).to_a
        else raise Error, "Elegí las páginas que quieras detectar."
        end
        @data["last_page"] = current
        @data["queue"] |= numbers
        @data["mode"] = @data["queue"].empty? ? "idle" : "running"
        persist
      end
    end

    def control(action)
      @lock.synchronize do
        case action
        when "pause"
          @data["mode"] = "paused" unless @data["queue"].empty?
        when "resume"
          @data["mode"] = "running" unless @data["queue"].empty?
        when "cancel"
          @data["queue"].clear
          @data["mode"] = "idle"
          @data["generation"] += 1
        else
          raise Error, "Acción desconocida."
        end
        persist
      end
    end

    def next_detection
      @lock.synchronize do
        return unless @data["mode"] == "running"

        queue = @data["queue"]
        number = queue.include?(@data["last_page"]) ? @data["last_page"] : queue.first
        [number, @data["generation"]] if number
      end
    end

    def finish_detection(number, generation, proposals: nil, error: nil)
      @lock.synchronize do
        return unless generation == @data["generation"]

        page = read_page(number)
        page["error"] = error
        unless error
          previous = page.fetch("zones")
          zones = merge_detection(page, proposals)
          page["detected"] = true
          if zones != previous
            page["zones"] = zones
            page["revision"] += 1
            page["approved"] = false
          end
        end
        @data["pages"][number.to_s] = page
        @data["queue"].delete(number)
        @data["mode"] = "idle" if @data["queue"].empty?
        persist
      end
    end

    def save_layout(number, revision, input)
      raise Error, "El formato de las zonas es inválido." unless input.is_a?(Array)

      edit_page(number, revision) do |page|
        existing = page.fetch("zones").to_h { |zone| [zone["id"], zone] }
        zones = input.map do |values|
          kind = values.fetch("kind")
          box = values.fetch("box")
          raise Error, "La categoría o el recuadro no es válido." unless KINDS.key?(kind) && OCR.valid_box?(box)
          id = values["id"]
          previous = id && existing.delete(id)
          raise Conflict, "Una zona cambió. Actualizá la página y volvé a intentar." if id && !previous

          if previous
            update_zone(previous, kind, box)
          else
            { "id" => SecureRandom.hex(8), "kind" => kind, "box" => box,
              "source" => "manual", "locked" => true }
          end
        end

        previous_ids = page.fetch("zones").map { |zone| zone["id"] }
        surviving_ids = zones.map { |zone| zone["id"] }.select { |id| previous_ids.include?(id) }
        page["manual_order"] = true if surviving_ids != previous_ids.intersection(surviving_ids)
        page["deleted"].concat(existing.values.map { |zone| zone.fetch("box") })
        page["zones"] = zones
        page["approved"] = false
      end
    end

    def approve(number, revision, value)
      edit_page(number, revision) do |page|
        unless page["detected"] || !page["zones"].empty?
          raise Error, "Detectá o dibujá las zonas antes de aprobar la página."
        end
        page["approved"] = value
        page["zones"].each { |zone| zone["locked"] = true } if value
      end
    end

    def save_text(number, revision, id, value)
      raise Error, "La transcripción debe ser texto." unless value.is_a?(String)

      edit_page(number, revision) do |page|
        zone = page["zones"].find { |entry| entry["id"] == id }
        raise NotFound, "La zona ya no existe." unless zone
        zone.merge!("text" => value, "text_source" => "manual", "locked" => true)
      end
    end

    def save_example(number)
      @lock.synchronize do
        validate_page!(number)
        page = read_page(number)
        raise Error, "Revisá la página antes de guardarla como ejemplo." unless page["approved"] && !page["zones"].empty?

        @data["examples"] ||= {}
        @data["examples"][number.to_s] = page["zones"].map { |zone| zone.slice("kind", "box") }
        persist
      end
    end

    def apply_examples
      @lock.synchronize do
        examples = Examples.new(@data.fetch("examples", {}))
        changed = 0
        @data["pages"].each_value do |page|
          next unless page["detected"] && !page["approved"]
          previous = page.fetch("zones")
          original = previous.map do |zone|
            next zone unless zone["source"] == "example" && !zone["locked"]
            zone.reject { |key, _| %w[model_kind example_page].include?(key) }
              .merge("kind" => zone.fetch("model_kind"), "source" => "model")
          end
          suggested = examples.propose(original)
          next if suggested == previous

          page["zones"] = suggested
          page["revision"] += 1
          changed += 1
        end
        persist if changed.positive?
        changed
      end
    end

    def approved_pages
      @lock.synchronize do
        check_removed!
        @data.fetch("pages").filter_map { |number, page| number.to_i if page["approved"] }.sort
      end
    end

    def cache_text(number, original, text, source, settings)
      @lock.synchronize do
        page = read_page(number)
        zone = page.fetch("zones").find { |entry| entry["id"] == original["id"] }
        unless page["approved"] && zone && zone.values_at("kind", "box") == original.values_at("kind", "box")
          raise Conflict, "La página #{number} cambió durante la exportación. Volvé a revisarla y exportá de nuevo."
        end
        return zone.fetch("text") if zone["text_source"] == "manual"

        zone.merge!("text" => text, "text_source" => source, "text_settings" => settings, "locked" => true)
        page["revision"] += 1
        persist
        text
      end
    end

    def export_directory
      File.join(@directory, "exports")
    end

    private

    def check_removed!
      raise NotFound, "El proyecto ya no existe." if @removed
    end

    def validate_page!(number)
      check_removed!
      raise NotFound, "La página no existe." unless number.between?(1, @data.fetch("total"))
    end

    def read_page(number)
      @data.fetch("pages").fetch(number.to_s) do
        { "zones" => [], "deleted" => [], "revision" => 0, "detected" => false, "approved" => false }
      end
    end

    def describe_page(number)
      page = read_page(number)
      copy = Marshal.load(Marshal.dump(page))
      copy.merge("number" => number, "queued" => @data["queue"].include?(number),
        "needs_review" => needs_review?(page))
    end

    def needs_review?(page)
      return false if page["approved"]
      return true if page["error"]
      zones = page.fetch("zones")
      zones.any? do |zone|
        %w[crop fallback].include?(zone["source"]) ||
          (zone["confidence"] && zone["confidence"] < 0.55) || %w[table code].include?(zone["kind"])
      end || zones.combination(2).any? { |left, right| OCR.overlap(left["box"], right["box"]) > 0.35 }
    end

    def edit_page(number, revision)
      @lock.synchronize do
        validate_page!(number)
        current = read_page(number)
        raise Conflict, "La página cambió. Revisá las zonas actualizadas y volvé a intentar." unless revision == current["revision"]
        updated = Marshal.load(Marshal.dump(current))
        yield updated
        updated["revision"] += 1
        @data["pages"][number.to_s] = updated
        persist
        describe_page(number)
      end
    end

    def update_zone(previous, kind, box)
      return previous if previous["kind"] == kind && previous["box"] == box

      updated = previous.reject { |key, _| %w[confidence model_kind example_page].include?(key) }
        .merge("kind" => kind, "box" => box, "locked" => true, "source" => "manual")
      updated = updated.reject { |key, _| %w[text text_source text_settings confidence].include?(key) } unless updated["text_source"] == "manual"
      updated
    end

    def merge_detection(page, proposals)
      previous = page.fetch("zones")
      unmatched = previous.dup
      matches = {}
      additions = proposals.filter_map do |proposal|
        box = proposal.fetch("box")
        match = unmatched.max_by { |zone| OCR.overlap(zone.fetch("box"), box) }
        if match && OCR.overlap(match.fetch("box"), box) >= (match["locked"] ? 0.40 : 0.60)
          unmatched.delete(match)
          matches[match["id"]] = match["locked"] ? match : proposal.merge("id" => match["id"])
          next matches[match["id"]]
        end
        next if page.fetch("deleted").any? { |deleted| OCR.overlap(deleted, box) >= 0.45 }
        next if previous.any? { |zone| zone["locked"] && OCR.overlap(zone.fetch("box"), box) >= 0.40 }
        proposal.merge("id" => SecureRandom.hex(8))
      end

      return additions + unmatched.select { |zone| zone["locked"] } unless page["manual_order"] || page["approved"]

      retained = previous.filter_map { |zone| matches[zone["id"]] || (zone if zone["locked"]) }
      retained + additions.reject { |zone| retained.any? { |old| old["id"] == zone["id"] } }
    end

    def persist
      check_removed!
      @data["updated_at"] = Time.now.utc.iso8601
      write_atomic(@state_file, JSON.generate(@data))
    end

    def write_atomic(path, contents)
      Tempfile.create([".write", ".tmp"], File.dirname(path), binmode: true) do |file|
        file.write(contents)
        file.close
        File.rename(file.path, path)
      end
    end
  end

  class Workspace
    def initialize(directory, detector)
      @directory = File.expand_path(directory)
      FileUtils.mkdir_p(@directory)
      @lock = Mutex.new
      @signal = ConditionVariable.new
      @projects = Dir.glob(File.join(@directory, "*", "project.json")).to_h do |path|
        project = Project.new(File.dirname(path))
        [project.id, project]
      end
      @detector = detector
      @worker = Thread.new { work }
    end

    def projects
      @lock.synchronize { @projects.values.dup }.map(&:summary).sort_by { |entry| entry.fetch("updated_at") }.reverse
    end

    def fetch(id)
      @lock.synchronize { @projects[id] } || raise(NotFound, "El proyecto no existe.")
    end

    def import(stream, filename)
      name = File.basename(filename.to_s).sub(/\.pdf\z/i, "").strip
      name = "Documento" if name.empty?
      Dir.mktmpdir(".import-", @directory) do |temporary|
        staging = File.join(temporary, "project")
        FileUtils.mkdir(staging)
        path = File.join(staging, "source.pdf")
        File.open(path, "wb") { |file| IO.copy_stream(stream, file) }
        File.open(path, "rb") do |file|
          raise Error, "Elegí un archivo PDF válido." unless file.read(1024).to_s.include?("%PDF-")
        end
        id = Digest::SHA256.file(path).hexdigest
        pages = PDF.new(path).page_count
        @lock.synchronize do
          return @projects[id] if @projects.key?(id)
          Project.create(staging, id, name, pages)
          destination = File.join(@directory, id)
          File.rename(staging, destination)
          @projects[id] = Project.new(destination)
        end
      end
    end

    def delete_projects(ids)
      Dir.mktmpdir(".delete-", @directory) do |staging|
        @lock.synchronize do
          selected = ids.uniq.filter_map { |id| @projects[id] }
          locked = []
          begin
            selected.each do |project|
              unless project.export_lock.try_lock
                name = project.summary.fetch("name")
                raise Conflict, "Esperá a que termine la exportación de «#{name}» para eliminarlo."
              end
              locked << project
            end
            selected.each do |project|
              project.detach(File.join(staging, project.id))
              @projects.delete(project.id)
            end
          ensure
            locked.each { |project| project.export_lock.unlock }
          end
          selected.length
        end
      end
    end

    def wake(project)
      @lock.synchronize do
        @preferred = project.id
        @signal.signal
      end
    end

    private

    def take_job
      @lock.synchronize do
        loop do
          ordered = @projects.values.sort_by { |project| project.id == @preferred ? 0 : 1 }
          ordered.each do |project|
            job = project.next_detection
            return [project, *job] if job
          end
          @signal.wait(@lock)
        end
      end
    end

    def work
      loop do
        project, number, generation = take_job
        begin
          proposals = @detector.detect(project.page_image(number))
          project.finish_detection(number, generation, proposals: proposals)
        rescue StandardError => error
          warn("Detección de página #{number}: #{error.message}")
          project.finish_detection(number, generation, error: error.is_a?(Error) ? error.message : "Falló el detector. Revisá el registro del editor.")
        end
      end
    end
  end
end
