require "rack"
require "uri"

module OCR
  class Web
    FILE_TYPES = {
      "/" => ["index.html", "text/html; charset=utf-8"],
      "/app.js" => ["app.js", "text/javascript; charset=utf-8"],
      "/style.css" => ["style.css", "text/css; charset=utf-8"]
    }.freeze

    def initialize(workspace, public_directory)
      @workspace = workspace
      @public_directory = public_directory
    end

    def call(env)
      request = Rack::Request.new(env)
      return json(403, "error" => "El editor solo acepta solicitudes locales.") unless local?(request)
      method = request.request_method
      path = request.path_info

      if method == "GET" && FILE_TYPES.key?(path)
        filename, type = FILE_TYPES.fetch(path)
        return response(200, File.binread(File.join(@public_directory, filename)), type)
      end

      case [method, path]
      when ["GET", "/api/health"]
        return json(200, "app" => "ocr-editor")
      when ["GET", "/favicon.ico"]
        return response(204, "", "image/x-icon")
      when ["GET", "/api/projects"]
        return json(200, "projects" => @workspace.projects)
      when ["POST", "/api/projects"]
        name = URI::DEFAULT_PARSER.unescape(request.get_header("HTTP_X_PDF_NAME").to_s)
        project = @workspace.import(request.body, name)
        return json(201, project.summary)
      when ["DELETE", "/api/projects"]
        ids = payload(request)["ids"]
        unless ids.is_a?(Array) && !ids.empty? && ids.all? { |id| id.is_a?(String) && /\A[a-f0-9]{64}\z/.match?(id) }
          raise Error, "Elegí los proyectos que querés eliminar."
        end
        return json(200, "deleted" => @workspace.delete_projects(ids))
      when ["GET", "/api/options"]
        return json(200, "kinds" => KINDS, "languages" => languages,
          "ignored" => Markdown::DEFAULT_IGNORED)
      end

      match = path.match(%r{\A/api/projects/([a-f0-9]{64})(/.*)?\z})
      raise NotFound, "La ruta no existe." unless match
      project = @workspace.fetch(match[1])
      project_route(request, project, match[2] || "")
    rescue NotFound => error
      json(404, "error" => error.message)
    rescue Conflict => error
      json(409, "error" => error.message)
    rescue Error, JSON::ParserError, KeyError, ArgumentError, TypeError => error
      json(422, "error" => error.message)
    rescue StandardError => error
      warn(error.full_message)
      json(500, "error" => "Falló el editor. Revisá el registro del programa.")
    end

    private

    def local?(request)
      return false unless %w[localhost 127.0.0.1].include?(request.host)
      site = request.get_header("HTTP_SEC_FETCH_SITE")
      return false if %w[cross-site same-site].include?(site)
      origin = request.get_header("HTTP_ORIGIN")
      origin.nil? || origin == request.base_url
    end

    def project_route(request, project, path)
      method = request.request_method
      case [method, path]
      when ["GET", ""]
        return json(200, project.summary.merge("index" => project.index))
      when ["POST", "/detect"]
        data = payload(request)
        project.queue(data.fetch("scope"), Integer(data.fetch("page")))
        @workspace.wake(project)
        return json(202, project.summary)
      when ["POST", "/queue"]
        project.control(payload(request).fetch("action"))
        @workspace.wake(project)
        return json(200, project.summary)
      when ["POST", "/examples"]
        data = payload(request)
        if data["action"] == "save"
          project.save_example(Integer(data.fetch("page")))
          return json(200, project.summary)
        end
        raise Error, "Acción desconocida." unless data["action"] == "apply"
        return json(200, "changed" => project.apply_examples)
      when ["POST", "/export"]
        data = payload(request)
        language = data.fetch("language")
        raise Error, "El idioma de OCR no está instalado." unless languages.include?(language)
        ignored = data.fetch("ignored")
        unless ignored.is_a?(Array) && ignored.all? { |kind| KINDS.key?(kind) }
          raise Error, "Hay categorías desconocidas en la exportación."
        end
        return json(201, Markdown.new(project, language: language, ignored: ignored,
          force_ocr: data["force_ocr"] == true).export)
      end

      if method == "GET" && (match = path.match(%r{\A/exports/(\d{8}-\d{6}-[a-f0-9]{6})/download\z}))
        file = Dir.glob(File.join(project.export_directory, match[1], "*.md")).first
        raise NotFound, "La exportación no existe." unless file
        label = URI.encode_www_form_component(File.basename(file)).gsub("+", "%20")
        return response(200, File.binread(file), "text/markdown; charset=utf-8",
          "content-disposition" => "attachment; filename*=UTF-8''#{label}")
      end

      page_match = path.match(%r{\A/pages/([1-9]\d*)(?:/(image|layout|review|text))?\z})
      raise NotFound, "La ruta no existe." unless page_match
      number = page_match[1].to_i
      page_route(request, project, number, page_match[2])
    end

    def page_route(request, project, number, action)
      case [request.request_method, action]
      when ["GET", nil]
        focus = request.params["focus"] == "1"
        page = project.page(number, focus: focus)
        @workspace.wake(project) if focus
        json(200, page)
      when ["GET", "image"]
        response(200, project.page_image(number), "image/png", "cache-control" => "private, max-age=86400")
      when ["PUT", "layout"]
        data = payload(request)
        json(200, project.save_layout(number, data.fetch("revision"), data.fetch("zones")))
      when ["PUT", "review"]
        data = payload(request)
        json(200, project.approve(number, data.fetch("revision"), data.fetch("approved") == true))
      when ["PUT", "text"]
        data = payload(request)
        json(200, project.save_text(number, data.fetch("revision"), data.fetch("id"), data.fetch("text")))
      else
        raise NotFound, "La ruta no existe."
      end
    end

    def languages
      @languages ||= OCR.run("tesseract", "--list-langs").lines.drop(1).map(&:strip).reject { |language| language == "osd" || language.empty? }
    end

    def payload(request)
      JSON.parse(request.body.read)
    end

    def json(status, object)
      response(status, JSON.generate(object), "application/json; charset=utf-8")
    end

    def response(status, body, type, extra = {})
      headers = {
        "content-type" => type, "content-length" => body.bytesize.to_s,
        "cache-control" => "no-store", "x-content-type-options" => "nosniff",
        "content-security-policy" => "default-src 'self'; style-src 'self'; frame-ancestors 'none'; object-src 'none'"
      }
      [status, headers.merge(extra), [body]]
    end
  end
end
