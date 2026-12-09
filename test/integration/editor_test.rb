require "test_helper"

class EditorTest < ActionDispatch::IntegrationTest
  include PdfTestFile

  setup { host! "127.0.0.1" }

  test "the web editor exposes a standalone manifest and service worker" do
    get root_path
    assert_response :success
    assert_select "link[rel=manifest][href=?]", pwa_manifest_path
    assert_select "script[type=importmap]"
    assert_select "button#export-open:not([disabled])", text: "Exportar .md"
    assert_select "dialog#export-dialog button", text: "Cancelar"
    assert_select "dialog#export-dialog #approval-warning"
    assert_select "#export-scope input#export-all[checked]"
    assert_select "#export-range-fields[hidden] input#export-range[disabled]"
    assert_select "#export-categories legend", text: "Categorías para incluir"
    assert_select "#zone-ocr[hidden] button#zone-ocr-run", text: "Rehacer OCR"

    get pwa_manifest_path
    assert_equal "application/manifest+json", response.media_type
    manifest = JSON.parse(response.body)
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
    assert_includes response.body, pwa_offline_path
    assert_includes response.headers.fetch("Cache-Control"), "no-store"

    get pwa_offline_path
    assert_response :success
    assert_select "h1", "El servidor local no está disponible"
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
      assert_response :unprocessable_content

      post url, params: settings, as: :json
      assert_response :success
      recognized = response.parsed_body.fetch("text")
      assert_match(/Mesa OCR prueba/i, recognized)
      assert_equal [title, empty, figure], first.reload.zones
      assert_equal 4, first.revision

      post recognize_api_project_page_path(project, 2), params: settings.merge(revision: 2, id: "body"), as: :json
      assert_response :success
      assert_match(/Segunda pagina/i, response.parsed_body.fetch("text"))

      put text_api_project_page_path(project, 1), params: { revision: 4, id: "title", text: recognized }, as: :json
      assert_response :success
      assert_equal [title.merge("text" => recognized), empty, figure], first.reload.zones
      assert first.approved?
    end
  end

  test "a PDF can be imported, edited, reviewed, exported and deleted" do
    with_pdf do |file|
      upload = Rack::Test::UploadedFile.new(file.path, "application/pdf", original_filename: "Guía de prueba.pdf")
      assert_difference "Project.count" do
        post api_projects_path, params: { pdf: upload }
      end
      assert_response :created
      fingerprint = response.parsed_body.fetch("id")

      assert_no_difference "Project.count" do
        file.rewind
        post api_projects_path, params: file.read,
          headers: { "CONTENT_TYPE" => "application/pdf", "X-Pdf-Name" => "Otra%20copia.pdf" }
      end
      assert_response :created
      assert_equal fingerprint, response.parsed_body.fetch("id")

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

      post examples_api_project_path(fingerprint), params: { action: "save", page: 2 }, as: :json
      assert_response :success
      assert_equal 1, response.parsed_body.fetch("examples")

      post export_api_project_path(fingerprint), params: { language: OCR.languages.first, ignored: [] }, as: :json
      assert_response :created
      export = response.parsed_body
      assert_includes export.fetch("markdown"), "# Transcripción manual"
      get "/api/projects/#{fingerprint}/exports/#{export.fetch('key')}/download"
      assert_response :success
      assert_equal export.fetch("markdown"), response.body.dup.force_encoding(Encoding::UTF_8)

      assert_difference "Project.count", -1 do
        delete api_projects_path, params: { ids: [fingerprint] }, as: :json
      end
      assert_response :success
      refute File.exist?(export.fetch("path"))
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
    with_pdf do |file|
      project = OCR::ProjectImport.from_pdf(file, "Reconocimiento.pdf")
      content = { "id" => "body", "kind" => "text", "box" => [0.06, 0.1, 0.92, 0.24] }
      header = content.merge("id" => "heading", "kind" => "header", "text" => "Ocultar encabezado",
        "text_source" => "manual")
      manual = content.merge("text" => "Transcripción revisada", "text_source" => "manual")
      project.pages.create!(number: 1, detected: true, zones: [header, content])
      project.pages.create!(number: 2, detected: true, approved: true, zones: [manual])
      settings = { language: OCR.languages.first, ignored: ["header"], force_ocr: true }

      post export_api_project_path(project), params: settings.merge(confirmed_unreviewed: 2), as: :json
      assert_response :conflict
      assert_equal [2], project.pages.where(approved: true).pluck(:number)

      post export_api_project_path(project), params: settings.merge(confirmed_unreviewed: 1), as: :json
      assert_response :created
      export = response.parsed_body
      markdown = File.read(export.fetch("path"))
      assert_equal 2, export.fetch("pages")
      assert_match(/\AMesa OCR[^\n]*\n\nTranscripción revisada\n\z/i, markdown)
      refute_match(/<!-- Página \d+ -->/, markdown)
      refute_includes markdown, "Ocultar encabezado"
      assert_equal [1, 2], project.pages.where(approved: true).order(:number).pluck(:number)
      assert_equal "ocr", project.page_at(1).zones.last.fetch("text_source")
      assert_equal "manual", project.page_at(2).zones.sole.fetch("text_source")

      get "/api/projects/#{project.fingerprint}/exports/#{export.fetch('key')}/download"
      assert_response :success
      assert_match(/\Aattachment/, response.headers.fetch("Content-Disposition"))
      assert_equal markdown, response.body.dup.force_encoding(Encoding::UTF_8)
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
      assert_response :created
      export = response.parsed_body
      assert_equal 1, export.fetch("pages")
      markdown = export.fetch("markdown")
      assert_match(/Segunda pagina/i, markdown)
      refute_match(/Mesa OCR|<!-- Página \d+ -->/i, markdown)
      assert_equal [2], project.pages.where(detected: true, approved: true).pluck(:number)
      refute project.page_at(1).persisted?
      assert_equal [1], project.reload.detection_queue

      get "/api/projects/#{project.fingerprint}/exports/#{export.fetch('key')}/download"
      assert_response :success
      assert_equal markdown, response.body.dup.force_encoding(Encoding::UTF_8)
    end
  end

  test "export reads whole columns in the displayed order and honors zones reordered by the user" do
    with_pdf do |file|
      project = OCR::ProjectImport.from_pdf(file, "Dos columnas.pdf")
      zones = [
        ["Izquierda uno", [0.08, 0.10, 0.46, 0.35]],
        ["Derecha uno", [0.53, 0.10, 0.90, 0.35]],
        ["Izquierda dos", [0.08, 0.39, 0.46, 0.65]],
        ["Derecha dos", [0.53, 0.39, 0.90, 0.65]]
      ].map do |text, box|
        { "id" => SecureRandom.hex(8), "kind" => "text", "box" => box,
          "text" => text, "text_source" => "manual" }
      end
      project.pages.create!(number: 1, detected: true, zones: zones)
      project.pages.create!(number: 2, detected: true, zones: zones)
      expected_order = [zones[0], zones[2], zones[1], zones[3]]

      get api_project_page_path(project, 1)
      assert_equal expected_order.pluck("id"), response.parsed_body.fetch("zones").pluck("id")

      put layout_api_project_page_path(project, 1), params: { revision: 0, zones: expected_order }, as: :json
      assert_response :success
      assert_equal false, response.parsed_body.fetch("manual_order")

      put layout_api_project_page_path(project, 2), params: { revision: 0, zones: zones.reverse }, as: :json
      assert_response :success
      assert_equal true, response.parsed_body.fetch("manual_order")

      post export_api_project_path(project), params: { language: OCR.languages.first, ignored: [],
        confirmed_unreviewed: 2 }, as: :json
      assert_response :created
      expected_text = (expected_order + zones.reverse).pluck("text").join("\n\n") + "\n"
      assert_equal expected_text, response.parsed_body.fetch("markdown")
      assert_equal expected_order.pluck("id"), project.page_at(1).zones.pluck("id")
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
      project.finish_detection(2, 4, proposals: [])
      assert_equal 3, project.page_at(2).revision
      assert_empty project.reload.detection_queue
    end
  end
end
