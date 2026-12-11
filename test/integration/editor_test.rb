require "test_helper"

class EditorTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper
  include PdfTestFile

  module OllamaTransport
    private

    def send_request(request, read_timeout:)
      handler = Thread.current[:editor_test_ollama_transport]
      handler ? handler.call(request) : super
    end
  end

  OCR::Ollama.prepend(OllamaTransport)

  setup do
    host! "127.0.0.1"
    Thread.current[:editor_test_ollama_transport] = ->(_request) do
      raise OCR::Ollama::Unavailable, I18n.t("jobs.errors.ollama_offline")
    end
  end

  teardown { Thread.current[:editor_test_ollama_transport] = nil }

  test "the web editor exposes a standalone manifest and service worker" do
    version = Rails.root.join("VERSION").read.strip

    get root_path
    assert_response :success
    assert_select "link[rel=manifest][href=?]", pwa_manifest_path
    assert_select "meta[name=application-version][content=?]", version
    assert_select "html.spectrum.spectrum--medium"
    assert_select "link[rel=stylesheet][href*='spectrum']"
    assert_select "script[type=importmap]"
    assert_select "header.masthead", count: 0
    assert_select "#home .home-actions a", text: "Administración"
    assert_select ".review-footer #approve", text: "Marcar como revisada"
    assert_select ".review-footer details", count: 0
    assert_select "button#export-open.spectrum-Button--accent:not([disabled])", text: "Exportar Markdown"
    assert_select "#export-run", text: "Descargar ZIP"
    assert_select "dialog#export-jobs-dialog", count: 0
    assert_select "dialog#export-dialog button", text: "Cancelar"
    assert_select "#export-progress-panel[hidden] progress#export-progress"
    assert_select "#export-progress-panel #export-stage[role=status]"
    assert_select "dialog#export-dialog #approval-warning"
    assert_select "#export-scope input#export-all[checked]"
    assert_select "#export-range-fields[hidden] input#export-range[disabled]"
    assert_select "#export-categories legend", text: "Categorías para incluir"
    assert_select "#export-ocr-model"
    assert_select "#zone-ocr-model"
    assert_select "#verify-ocr:not([checked])"
    assert_select "#export-form input#force-ocr", count: 0
    assert_select "#zone-ocr[hidden] button#zone-ocr-run", text: "Rehacer OCR"
    assert_select "#zone-ocr[hidden] button#zone-ocr-compare", text: "Comparar con Ollama"

    get pwa_manifest_path
    assert_equal "application/manifest+json", response.media_type
    manifest = JSON.parse(response.body)
    assert_equal version, manifest.fetch("version")
    assert_equal "standalone", manifest.fetch("display")
    assert_equal root_path, manifest.fetch("start_url")
    manifest.fetch("icons").each do |icon|
      get icon.fetch("src")
      assert_response :success
      assert_equal icon.fetch("sizes").split("x").map(&:to_i), OCR::PDF.dimensions(response.body)
    end

    get pwa_service_worker_path
    assert_response :success
    assert_match(/javascript/, response.media_type)
    assert_includes response.body, %(const version = "#{version}";)
    assert_includes response.body, '`${cachePrefix}v${version}-${stylesheets.join("-")}`'
    assert_match(/const stylesheets = \[.*spectrum.*\];/, response.body)
    assert_includes response.body, "cache.addAll([offlinePage, ...stylesheets])"
    assert_includes response.body, pwa_offline_path
    assert_includes response.headers.fetch("Cache-Control"), "no-store"

    get pwa_offline_path
    assert_response :success
    assert_select "meta[name=application-version][content=?]", version
    assert_select "link[rel=stylesheet][href*='spectrum']"
    assert_select "header", count: 0
    assert_select "h1", "El servidor local no está disponible"

    get api_health_path
    assert_response :success
    assert_equal({ "app" => "ocr-editor", "version" => version }, response.parsed_body)
  end

  test "OCR recognizes only the selected text or title and leaves the transcription as a draft" do
    with_pdf do |file|
      project = OCR::ProjectImport.from_pdf(file, "OCR por zona.pdf")
      title = { "id" => "title", "kind" => "title", "box" => [0.06, 0.1, 0.92, 0.24],
        "text" => "Título corregido", "text_source" => "manual", "locked" => true }
      empty = { "id" => "empty", "kind" => "text", "box" => [0.06, 0.5, 0.92, 0.7],
        "text" => "Texto guardado", "text_source" => "manual" }
      figure = empty.merge("id" => "figure", "kind" => "figure")
      body = title.merge("id" => "body", "kind" => "text").except("text", "text_source")
      first = project.pages.create!(number: 1, revision: 4, approved: true, zones: [title, empty, figure])
      project.pages.create!(number: 2, revision: 2, zones: [body])
      settings = { revision: 4, id: "title", language: OCR.languages.first }
      url = recognize_api_project_page_path(project, 1)

      post url, params: settings.merge(revision: 3), as: :json
      assert_response :conflict
      post url, params: settings.merge(language: "missing"), as: :json
      assert_response :unprocessable_content
      post url, params: settings.merge(id: "figure"), as: :json
      assert_response :unprocessable_content
      post url, params: settings.merge(id: "empty"), as: :json
      assert_response :accepted
      failure = finish_ocr_task(project, status: "failed")
      assert_equal "No se reconoció texto en la zona.", failure.fetch("error")

      post url, params: settings, as: :json
      assert_response :accepted
      queued = response.parsed_body
      assert_equal "queued", queued.fetch("status")
      get api_project_page_path(project, 1)
      assert_includes response.parsed_body.fetch("ocr_tasks"), queued
      assert_no_enqueued_jobs only: RunOcrTaskJob do
        post url, params: settings, as: :json
      end
      assert_equal queued.fetch("id"), response.parsed_body.fetch("id")
      result = finish_ocr_task(project).fetch("result")
      assert_equal 1, result.dig("fallback", "count")
      recognized = result.fetch("text")
      assert_match(/Mesa OCR prueba/i, recognized)
      assert_equal [title, empty, figure], first.reload.zones
      assert_equal 4, first.revision

      post recognize_api_project_page_path(project, 2), params: settings.merge(revision: 2, id: "body"), as: :json
      assert_response :accepted
      assert_match(/Segunda pagina/i, finish_ocr_task(project).fetch("result").fetch("text"))

      put text_api_project_page_path(project, 1), params: { revision: 4, id: "title", text: recognized }, as: :json
      assert_response :success
      assert_equal [title.merge("text" => recognized), empty, figure], first.reload.zones
      assert first.approved?
    end
  end

  test "GLM-OCR supplies the default zone draft and exported text even with Tesseract comparison enabled" do
    glm_text = "Lectura de GLM para la prueba"
    generate_requests = []
    Thread.current[:editor_test_ollama_transport] = ->(request) do
      if request.path == "/api/tags"
        { "models" => [{ "name" => "glm-ocr:q8_0", "size" => 1, "capabilities" => ["vision"] }] }
      else
        assert_equal "/api/generate", request.path
        generate_requests << JSON.parse(request.body)
        { "done" => true, "done_reason" => "stop", "response" => glm_text }
      end
    end

    with_pdf do |file|
      project = OCR::ProjectImport.from_pdf(file, "Lectura principal.pdf")
      zone = { "id" => "body", "kind" => "text", "box" => [0.06, 0.1, 0.92, 0.24] }
      page = project.pages.create!(number: 1, detected: true, approved: true, zones: [zone])
      language = OCR.languages.first

      post recognize_api_project_page_path(project, 1), params: { language: language, revision: page.revision, id: "body" }, as: :json
      assert_response :accepted
      draft = finish_ocr_task(project).fetch("result")
      assert_equal glm_text, draft.fetch("text")
      refute draft.key?("fallback")
      refute draft.key?("verification")
      assert_equal [zone], page.reload.zones

      settings = { language: language, ignored: [] }
      post export_api_project_path(project), params: settings, as: :json
      assert_response :accepted
      task = finish_ocr_task(project)
      export = task.fetch("result")
      refute export.key?("fallback")
      refute export.key?("verification")
      assert_equal "#{glm_text}\n", download_markdown(project, task)

      post export_api_project_path(project), params: settings.merge(verify_ocr: true), as: :json
      assert_response :accepted
      task = finish_ocr_task(project)
      export = task.fetch("result")
      report = export.fetch("verification")
      assert_equal [1, 1, 0], report.values_at("checked", "differences", "unavailable")
      assert_equal glm_text, report.fetch("samples").sole.fetch("ollama")
      assert_match(/Mesa OCR prueba/i, report.fetch("samples").sole.fetch("tesseract"))
      assert_equal ["glm-ocr:q8_0"] * 3, generate_requests.pluck("model")
      assert_equal "#{glm_text}\n", download_markdown(project, task)
    end
  end

  test "Ollama comparison queues separately from ordinary recognition" do
    Thread.current[:editor_test_ollama_transport] = ->(_request) do
      { "models" => [{ "name" => "glm-ocr:q8_0", "size" => 1, "capabilities" => ["vision"] }] }
    end

    with_pdf do |file|
      project = OCR::ProjectImport.from_pdf(file, "Comparación OCR.pdf")
      zone = { "id" => "snippet", "kind" => "code", "box" => [0.06, 0.1, 0.92, 0.24], "text" => "Texto guardado" }
      page = project.pages.create!(number: 1, revision: 4, approved: true, zones: [zone])
      url = recognize_api_project_page_path(project, 1)
      settings = { revision: 4, id: "snippet", language: OCR.languages.first }

      post url, params: settings, as: :json
      assert_response :accepted
      recognition = response.parsed_body

      assert_no_enqueued_jobs only: RunOcrTaskJob do
        post url, params: settings.merge(compare: true, model: "no-configurado"), as: :json
      end
      assert_response :unprocessable_content

      assert_enqueued_jobs 1, only: RunOcrTaskJob do
        post url, params: settings.merge(compare: true, model: "glm-ocr:q8_0"), as: :json
      end
      assert_response :accepted
      comparison = response.parsed_body
      assert_equal "compare", comparison.fetch("kind")
      assert_equal "glm-ocr:q8_0", project.ocr_tasks.find(comparison.fetch("id")).settings.fetch("model")
      assert_no_enqueued_jobs only: RunOcrTaskJob do
        post url, params: settings.merge(compare: true), as: :json
      end
      assert_equal comparison.fetch("id"), response.parsed_body.fetch("id")

      get api_project_page_path(project, 1)
      assert_equal [comparison, recognition], response.parsed_body.fetch("ocr_tasks")
      assert_equal [zone], page.reload.zones
      assert page.approved?
    end
  end

  test "OCR exposes available vision models and honors the selected engine in recognition and export" do
    previous_url = ENV["OCR_OLLAMA_URL"]
    ENV["OCR_OLLAMA_URL"] = "https://example.com/ollama/api/"
    generated = []
    Thread.current[:editor_test_ollama_transport] = ->(request) do
      case request.path
      when "/api/tags"
        { "models" => [
          { "name" => "qwen3.5:9b", "size" => 1, "capabilities" => ["vision"] },
          { "name" => "text-only:latest", "size" => 1, "capabilities" => ["completion"] },
          { "name" => "cloud:latest", "size" => 1, "remote_model" => "cloud", "capabilities" => ["vision"] }
        ] }
      when "/ollama/api/tags"
        { "models" => [{ "name" => "remote-vision:latest" }] }
      when "/ollama/api/show"
        assert_equal "remote-vision:latest", JSON.parse(request.body).fetch("model")
        { "capabilities" => ["vision"] }
      when "/api/generate", "/ollama/api/generate"
        generated << [request.path, JSON.parse(request.body).fetch("model")]
        { "done" => true, "response" => "Lectura por Ollama" }
      else
        flunk "Unexpected Ollama request #{request.path}"
      end
    end

    get api_options_path
    assert_response :success
    assert_equal ["qwen3.5:9b"], response.parsed_body.fetch("ollama_models")
    assert_equal ["remote-vision:latest"], response.parsed_body.fetch("ollama_remote_models")

    with_pdf do |file|
      project = OCR::ProjectImport.from_pdf(file, "Motores OCR.pdf")
      zone = { "id" => "body", "kind" => "text", "box" => [0.06, 0.1, 0.92, 0.24] }
      page = project.pages.create!(number: 1, detected: true, approved: true, zones: [zone])
      language = OCR.languages.first
      url = recognize_api_project_page_path(project, 1)
      settings = { language: language, revision: page.revision, id: "body" }

      post url, params: settings.merge(engine: "tesseract"), as: :json
      assert_response :accepted
      result = finish_ocr_task(project).fetch("result")
      assert_match(/Mesa OCR prueba/i, result.fetch("text"))
      refute result.key?("fallback")
      assert_empty generated

      post url, params: settings.merge(engine: "ollama", model: "qwen3.5:9b"), as: :json
      assert_response :accepted
      assert_equal "Lectura por Ollama", finish_ocr_task(project).dig("result", "text")

      post export_api_project_path(project), params: {
        language: language, ignored: [], engine: "ollama_remote", model: "remote-vision:latest"
      }, as: :json
      assert_response :accepted
      assert_equal "Lectura por Ollama\n", download_markdown(project, finish_ocr_task(project))
      assert_equal [["/api/generate", "qwen3.5:9b"], ["/ollama/api/generate", "remote-vision:latest"]], generated
    end
  ensure
    ENV["OCR_OLLAMA_URL"] = previous_url
  end

  test "a PDF can be imported, edited, reviewed, exported and deleted" do
    with_pdf do |file|
      upload = Rack::Test::UploadedFile.new(file.path, "application/pdf", original_filename: "Guía de prueba.pdf")
      assert_no_difference "Project.count" do
        post api_projects_path, params: { pdf: upload }
      end
      assert_response :accepted
      assert_equal "queued", response.parsed_body.fetch("status")
      fingerprint = nil
      assert_difference "Project.count" do
        fingerprint = finish_import
      end

      assert_no_difference "Project.count" do
        file.rewind
        post api_projects_path, params: file.read,
          headers: { "CONTENT_TYPE" => "application/pdf", "X-Pdf-Name" => "Otra%20copia.pdf" }
        assert_response :accepted
        assert_equal fingerprint, finish_import
      end

      get image_api_project_page_path(fingerprint, 2)
      assert_response :success
      assert_equal "image/png", response.media_type

      get api_project_page_path(fingerprint, 2), params: { focus: 1 }
      assert_equal 0, response.parsed_body.fetch("revision")
      assert_equal 2, Project.find_by!(fingerprint: fingerprint).last_page

      zone = { kind: "title", box: [0.05, 0.05, 0.85, 0.32] }
      put layout_api_project_page_path(fingerprint, 2), params: { revision: 0, zones: [zone] }, as: :json
      assert_response :success
      zone_id = response.parsed_body.fetch("zones").sole.fetch("id")

      put review_api_project_page_path(fingerprint, 2), params: { revision: 0, approved: true }, as: :json
      assert_response :conflict

      put text_api_project_page_path(fingerprint, 2),
        params: { revision: 1, id: zone_id, text: "Transcripción manual" }, as: :json
      assert_response :success

      put review_api_project_page_path(fingerprint, 2), params: { revision: 2, approved: true }, as: :json
      assert_response :success

      post "/api/projects/#{fingerprint}/examples", params: { action: "save", page: 2 }, as: :json
      assert_response :not_found

      post export_api_project_path(fingerprint), params: { language: OCR.languages.first, ignored: [] }, as: :json
      assert_response :accepted
      task = finish_ocr_task(fingerprint)
      assert_match(/\A# Segunda pagina\n\z/i, download_markdown(fingerprint, task))
      assert_equal "Transcripción manual", Project.find_by!(fingerprint: fingerprint).page_at(2).zones.sole.fetch("text")

      assert_difference "Project.count", -1 do
        delete api_projects_path, params: { ids: [fingerprint] }, as: :json
      end
      assert_response :success
    end
  end

  test "bulk approval checks the pending count, locks zones and skips undetected pages without zones" do
    project = Project.create!(fingerprint: "a" * 64, name: "Cuatro páginas", total: 4)
    zone = { "id" => "zone", "kind" => "text", "box" => [0.1, 0.1, 0.4, 0.4], "text" => "Texto" }
    detected = project.pages.create!(number: 1, detected: true, zones: [zone], revision: 2)
    manual = project.pages.create!(number: 2, zones: [zone], revision: 1)
    previously_approved = project.pages.create!(number: 3, detected: true, approved: true, revision: 4)

    get api_project_path(project)
    assert_equal true, response.parsed_body.fetch("index").fetch("2").fetch("reviewable")

    assert_no_difference -> { project.pages.where(approved: true).count } do
      put approve_all_api_project_pages_path(project), params: { unreviewed: 3, reviewable: 1 }, as: :json
      assert_response :conflict
    end

    put approve_all_api_project_pages_path(project), params: { unreviewed: 3, reviewable: 2 }, as: :json
    assert_response :success
    assert_equal 2, response.parsed_body.fetch("approved")
    assert_equal [1, 2, 3], project.pages.where(approved: true).order(:number).pluck(:number)
    assert_equal [3, 2, 4], [detected.reload.revision, manual.reload.revision, previously_approved.reload.revision]
    assert_equal zone.merge("locked" => true), detected.zones.sole
    assert_equal zone.merge("locked" => true), manual.zones.sole
    assert_equal false, project.page_at(4).persisted?
  end

  test "a full export approves the pending pages and downloads one document in page order" do
    first_page = <<~PDF
      BT /F1 22 Tf 40 290 Td (Mesa OCR prueba) Tj ET
      BT /F1 12 Tf 3 Tr 40 274 Td (Texto digital invisible) Tj ET
    PDF
    with_pdf(first_page: first_page) do |file|
      project = OCR::ProjectImport.from_pdf(file, "Reconocimiento.pdf")
      language = OCR.languages.first
      content = { "id" => "body", "kind" => "text", "box" => [0.06, 0.1, 0.92, 0.24] }
      header = content.merge("id" => "heading", "kind" => "header", "text" => "Ocultar encabezado",
        "text_source" => "manual")
      manual = content.merge("text" => "Transcripción revisada", "text_source" => "manual")
      cached = content.merge("text" => "Transcripción anterior", "text_source" => "pdf",
        "text_settings" => { "language" => language, "dpi" => OCR::PDF::OCR_DPI, "force_ocr" => false })
      project.pages.create!(number: 1, detected: true, zones: [header, cached])
      project.pages.create!(number: 2, detected: true, approved: true, zones: [manual])
      settings = { language: language, ignored: ["header"], force_ocr: false }

      post export_api_project_path(project), params: settings.merge(confirmed_unreviewed: 2), as: :json
      assert_response :conflict
      assert_equal [2], project.pages.where(approved: true).pluck(:number)

      post export_api_project_path(project), params: settings.merge(confirmed_unreviewed: 1), as: :json
      assert_response :accepted
      queued = response.parsed_body
      assert_equal "queued", queued.fetch("status")
      assert_equal [2], project.pages.where(approved: true).pluck(:number)
      get api_project_path(project)
      assert_equal queued, response.parsed_body.fetch("export_task")
      task = finish_ocr_task(project, id: queued.fetch("id"))
      assert_equal "packaging", task.fetch("phase")
      assert_equal 2, task.fetch("processed")
      assert_equal 2, task.fetch("total")
      export = task.fetch("result")
      assert_equal 2, export.fetch("pages")
      assert_equal 2, export.dig("fallback", "count")
      refute export.key?("markdown")
      refute export.key?("path")
      staged_file = project.ocr_tasks.find(task.fetch("id")).export_file
      assert staged_file.file?
      get api_project_path(project)
      assert_nil response.parsed_body.fetch("export_task")
      refute response.parsed_body.key?("exports")

      markdown = download_markdown(project, task)
      assert_match(/\Aattachment/, response.headers.fetch("Content-Disposition"))
      assert_includes response.headers.fetch("Content-Disposition"), "Reconocimiento.zip"
      assert_equal response.body.bytesize.to_s, response.headers.fetch("Content-Length")
      assert_match(/\AMesa OCR prueba\n\nSegunda pagina\n\z/i, markdown)
      refute_match(/<!-- Página \d+ -->/, markdown)
      refute_includes markdown, "Ocultar encabezado"
      assert_equal [1, 2], project.pages.where(approved: true).order(:number).pluck(:number)
      assert_equal "ocr", project.page_at(1).zones.last.fetch("text_source")
      assert_equal manual, project.page_at(2).zones.sole

      refute staged_file.dirname.exist?
      refute project.ocr_tasks.exists?(task.fetch("id"))
      get download_export_api_project_path(project, export_id: task.fetch("id"))
      assert_response :not_found
    end
  end

  test "a partial export detects and approves only selected pages" do
    with_pdf do |file|
      project = OCR::ProjectImport.from_pdf(file, "Selección.pdf")
      project.update!(mode: "paused", detection_queue: [1, 2])
      settings = { language: OCR.languages.first, ignored: [], confirmed_unreviewed: 1 }

      [nil, [], [0], [3], ["2"]].each do |invalid|
        post export_api_project_path(project), params: settings.merge(page_numbers: invalid), as: :json
        assert_response :unprocessable_content
      end

      post export_api_project_path(project), params: settings.merge(page_numbers: [2], confirmed_unreviewed: 2), as: :json
      assert_response :conflict
      assert_empty project.pages

      post export_api_project_path(project), params: settings.merge(page_numbers: [2, 2]), as: :json
      assert_response :accepted
      task = finish_ocr_task(project)
      assert_equal 1, task.fetch("result").fetch("pages")
      markdown = download_markdown(project, task)
      assert_match(/Segunda pagina/i, markdown)
      refute_match(/Mesa OCR|<!-- Página \d+ -->/i, markdown)
      assert_equal [2], project.pages.where(detected: true, approved: true).pluck(:number)
      refute project.page_at(1).persisted?
      assert_equal [1], project.reload.detection_queue

    end
  end

  test "the export archive contains the Markdown and unmodified figure and formula crops" do
    first_page = <<~PDF
      0.1 0.3 0.9 rg 30 235 250 80 re f
      0 0 0 rg BT /F1 18 Tf 36 170 Td (Texto entre recortes) Tj ET
      0.8 0.2 0.1 RG 5 w 40 46 m 80 100 200 25 300 100 c S
    PDF
    with_pdf(first_page: first_page) do |file|
      project = OCR::ProjectImport.from_pdf(file, "Selección gráfica.pdf")
      figure_box = [0.05, 0.08, 0.90, 0.35]
      formula_box = [0.08, 0.68, 0.92, 0.90]
      zones = [
        { kind: "figure", box: figure_box },
        { kind: "text", box: [0.08, 0.42, 0.92, 0.56] },
        { kind: "formula", box: formula_box }
      ]
      put layout_api_project_page_path(project, 1), params: { revision: 0, zones: zones }, as: :json
      assert_response :success
      put review_api_project_page_path(project, 1), params: { revision: 1, approved: true }, as: :json
      assert_response :success

      post export_api_project_path(project), params: { language: OCR.languages.first, ignored: [] }, as: :json
      assert_response :accepted
      task = finish_ocr_task(project)
      assert_equal 1, task.dig("result", "fallback", "count")

      assert_equal "Selección gráfica.zip", task.dig("result", "filename")
      entries = download_archive(project, task)
      folder = "Selección gráfica"
      markdown_path = "#{folder}/#{folder}.md"
      markdown = entries.fetch(markdown_path).dup.force_encoding(Encoding::UTF_8)
      assert_match(/\A!\[Figura de la página 1\]\((assets\/.+\.png)\)\n\nTexto entre recortes\n\n!\[Fórmula de la página 1\]\((assets\/.+\.png)\)\n\z/i, markdown)
      image_paths = markdown.scan(/^!\[.*\]\((assets\/.+\.png)\)$/).flatten.map { |path| "#{folder}/#{path}" }
      assert_equal [markdown_path, *image_paths].sort, entries.keys.sort

      image = project.with_pdf { |pdf| pdf.render(1, dpi: OCR::PDF::OCR_DPI) }
      image_paths.zip([figure_box, formula_box]).each do |path, box|
        assert OCR::PDF.crop(image, box) == entries.fetch(path), "Unexpected PNG for #{path}"
      end
    end
  end

  test "abandoned ZIP downloads expire and completed exports are absent from administration" do
    with_pdf do |file|
      project = OCR::ProjectImport.from_pdf(file, "Descarga temporal.pdf")
      project.pages.create!(number: 1, detected: true, approved: true, zones: [])

      post export_api_project_path(project), params: { language: OCR.languages.first, ignored: [] }, as: :json
      assert_response :accepted
      task = project.ocr_tasks.find(finish_ocr_task(project).fetch("id"))
      assert_enqueued_with(job: ExpireExportJob, args: [task.id], at: task.updated_at + ExpireExportJob::RETENTION)
      assert task.export_file.exist?

      get admin_jobs_path, params: { kind: "export" }
      assert_response :success
      assert_select ".admin-job", count: 0

      head download_export_api_project_path(project, export_id: task.id)
      assert_response :method_not_allowed
      assert task.export_file.exist?

      perform_enqueued_jobs(only: ExpireExportJob, at: task.updated_at + ExpireExportJob::RETENTION)
      refute task.export_file.dirname.exist?
      refute OcrTask.exists?(task.id)
      get api_project_ocr_task_path(project, task)
      assert_response :not_found
    end
  end

  test "export reads whole columns in the displayed order and honors zones reordered by the user" do
    blocks = [
      ["Left One", 36, 260, [0.08, 0.10, 0.46, 0.35]],
      ["Right One", 190, 260, [0.53, 0.10, 0.90, 0.35]],
      ["Left Two", 36, 155, [0.08, 0.39, 0.46, 0.65]],
      ["Right Two", 190, 155, [0.53, 0.39, 0.90, 0.65]]
    ]
    page_commands = blocks.map { |text, x, y, _box| "BT /F1 18 Tf #{x} #{y} Td (#{text}) Tj ET" }.join("\n")
    with_pdf(first_page: page_commands, second_page: page_commands) do |file|
      project = OCR::ProjectImport.from_pdf(file, "Dos columnas.pdf")
      zones = blocks.map do |_text, _x, _y, box|
        { "id" => SecureRandom.hex(8), "kind" => "text", "box" => box }
      end
      column_order = [zones[0], zones[2], zones[1], zones[3]]
      project.pages.create!(number: 1, detected: true, zones: zones)
      project.pages.create!(number: 2, zones: zones)

      get api_project_page_path(project, 1)
      assert_equal column_order.pluck("id"), response.parsed_body.fetch("zones").pluck("id")

      put layout_api_project_page_path(project, 2), params: { revision: 0, zones: column_order }, as: :json
      assert_response :success
      assert_equal false, response.parsed_body.fetch("manual_order")

      put layout_api_project_page_path(project, 2), params: { revision: 1, zones: zones.reverse }, as: :json
      assert_response :success
      assert_equal true, response.parsed_body.fetch("manual_order")

      post export_api_project_path(project), params: { language: OCR.languages.first, ignored: [],
        confirmed_unreviewed: 2 }, as: :json
      assert_response :accepted
      expected_text = ["Left One", "Left Two", "Right One", "Right Two", "Right Two", "Left Two", "Right One", "Left One"].join("\n\n") + "\n"
      assert_equal expected_text, download_markdown(project, finish_ocr_task(project))
      assert_equal column_order.pluck("id"), project.page_at(1).zones.pluck("id")
    end
  end

  test "the legacy import preserves the page, queue, examples and original PDF" do
    with_pdf do |file|
      fingerprint = Digest::SHA256.file(file.path).hexdigest
      zones = [{ "id" => "legacy-zone", "kind" => "text", "box" => [0.1, 0.1, 0.5, 0.4],
        "text" => "Ya corregido", "text_source" => "manual", "locked" => true }]
      page = { "zones" => zones, "deleted" => [], "revision" => 3, "detected" => true, "approved" => true }
      state = {
        "id" => fingerprint, "name" => "Archivo anterior", "total" => 2, "last_page" => 2,
        "mode" => "paused", "queue" => [1, 2], "generation" => 4, "updated_at" => "2026-01-01T13:00:00Z",
        "pages" => { "2" => page }, "examples" => { "2" => zones.map { |zone| zone.slice("kind", "box") } }
      }

      project = OCR::ProjectImport.new(file, "Archivo anterior.pdf").call(legacy: state)
      assert project.source_pdf.attached?
      assert_equal state.fetch("updated_at"), project.reload.updated_at.utc.iso8601
      assert_equal [2, "paused", [1, 2], 4], [project.last_page, project.mode, project.detection_queue, project.detection_generation]
      assert_equal "Ya corregido", project.page_at(2).zones.sole.fetch("text")
      assert_equal 3, project.page_at(2).revision
      assert_equal 1, project.page_examples.count

      get api_project_path(fingerprint)
      assert_response :success
      assert_equal [1, 2], response.parsed_body.fetch("queued_pages")
      assert_equal ["2"], response.parsed_body.fetch("index").keys
      refute response.parsed_body.key?("examples")
      refute response.parsed_body.key?("examples_task")

      file.rewind
      assert_no_difference "Project.count" do
        assert_equal project, OCR::ProjectImport.new(file, "Archivo anterior.pdf").call(legacy: state)
      end

      post queue_api_project_path(fingerprint), params: { action: "resume" }, as: :json
      assert_response :success
      assert_equal [2, 4], project.reload.next_detection

      post queue_api_project_path(fingerprint), params: { action: "pause" }, as: :json
      assert_response :success
      assert_equal "paused", response.parsed_body.fetch("mode")
      assert_equal [1, 2], project.reload.detection_queue

      post queue_api_project_path(fingerprint), params: { action: "cancel" }, as: :json
      assert_response :success
      assert_empty response.parsed_body.fetch("queued_pages")
      project.finish_detection(2, 4, proposals: [])
      assert_equal 3, project.page_at(2).revision
      assert_empty project.reload.detection_queue
    end
  end

  test "administration follows detection progress and cancellation across projects" do
    project = Project.create!(fingerprint: "b" * 64, name: "Manual de prueba", total: 3)
    post detect_api_project_path(project), params: { scope: "book", page: 2 }, as: :json
    assert_response :accepted
    task = project.ocr_tasks.find_by!(kind: "detect")
    assert_equal ["queued", 0, 3], task.values_at(:status, :processed, :total)

    number, generation = project.start_detection
    assert_equal 2, number
    assert_equal ["running", 2], task.reload.values_at(:status, :page_number)
    project.finish_detection(number, generation, proposals: [])
    get admin_jobs_path, params: { kind: "detect" }
    assert_response :success
    assert_select ".admin-job progress[value='1'][max='3']"
    assert_select ".admin-job", text: /Manual de prueba/

    post queue_api_project_path(project), params: { action: "pause" }, as: :json
    assert_response :success
    assert_equal "paused", task.reload.status
    post queue_api_project_path(project), params: { action: "cancel" }, as: :json
    assert_response :success
    assert_equal ["cancelled", 1, 3], task.reload.values_at(:status, :processed, :total)
    get admin_path, params: { status: "cancelled" }
    assert_response :success
    assert_select "small", text: "Mesa OCR v#{Rails.root.join('VERSION').read.strip}"
    assert_select ".admin-job .state-label", text: "Cancelado"
    get admin_path, params: { status: "cancelled", locale: "en" }
    assert_response :success
    assert_select "html[lang='en'] h1", "Administration"
    assert_select ".admin-job .state-label", text: "Cancelled"
    assert_select ".admin-job h3", text: "Region detection"
  end

  test "a queue enqueue error returns 503 for detection and a failed job for an import" do
    adapter = ActiveJob::QueueAdapters::TestAdapter.new
    def adapter.enqueue(_job)
      raise SolidQueue::Job::EnqueueError, "queue database unavailable"
    end
    DetectPagesJob.enable_test_adapter(adapter)
    RunOcrTaskJob.enable_test_adapter(adapter)

    project = Project.create!(fingerprint: "d" * 64, name: "Cola no disponible", total: 2)
    post detect_api_project_path(project), params: { scope: "page", page: 2 }, as: :json
    assert_response :service_unavailable
    assert_equal I18n.t("jobs.errors.unavailable"), response.parsed_body.fetch("error")
    assert_equal [2], project.reload.detection_queue

    with_pdf do |pdf|
      post "/api/projects", params: pdf.read, headers: { "Content-Type" => "application/pdf" }
      assert_response :accepted
      assert_equal ["failed", I18n.t("jobs.errors.unavailable")], response.parsed_body.values_at("status", "error")
      refute OcrTask.find(response.parsed_body.fetch("id")).source_upload.attached?
    end
  ensure
    DetectPagesJob.disable_test_adapter
    RunOcrTaskJob.disable_test_adapter
  end

  private

  def download_markdown(project, task)
    entries = download_archive(project, task)
    entries.select { |path, _contents| path.end_with?(".md") }.values.sole.dup.force_encoding(Encoding::UTF_8)
  end

  def download_archive(project, task)
    get download_export_api_project_path(project, export_id: task.fetch("id"))
    assert_response :success
    assert_equal "application/zip", response.media_type
    zip = Zip::File.open_buffer(response.body)
    zip.entries.to_h do |entry|
      path = entry.name.dup.force_encoding(Encoding::UTF_8)
      [path, zip.read(entry)]
    end
  end

  def finish_import
    id = response.parsed_body.fetch("id")
    perform_enqueued_jobs(only: RunOcrTaskJob)
    get "/api/imports/#{id}"
    assert_response :success
    assert_equal "completed", response.parsed_body.fetch("status")
    response.parsed_body.fetch("result").fetch("project_id")
  end

  def finish_ocr_task(project, id: response.parsed_body.fetch("id"), status: "completed")
    perform_enqueued_jobs(only: RunOcrTaskJob)
    get api_project_ocr_task_path(project, id)
    assert_response :success
    assert_equal status, response.parsed_body.fetch("status")
    response.parsed_body
  end
end
