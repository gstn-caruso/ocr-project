class Page < ApplicationRecord
  belongs_to :project

  def details
    {
      "number" => number, "zones" => zones_in_reading_order, "deleted" => deleted_boxes, "revision" => revision,
      "detected" => detected, "approved" => approved, "error" => error, "manual_order" => manual_order,
      "queued" => project.detection_queue.include?(number), "needs_review" => needs_review?
    }
  end

  def index_entry
    { "detected" => detected, "approved" => approved, "error" => error,
      "needs_review" => needs_review?, "reviewable" => reviewable? }
  end

  def reviewable?
    detected? || zones.any?
  end

  def zones_in_reading_order
    return zones if !detected? || approved? || manual_order?

    OCR::ReadingOrder.sort(zones)
  end

  def save_layout(expected_revision, input)
    raise OCR::Error, "El formato de las zonas es inválido." unless input.is_a?(Array)

    edit(expected_revision) do |page|
      existing = page.zones.index_by { |zone| zone.fetch("id") }
      replacement = input.map do |values|
        raise OCR::Error, "El formato de las zonas es inválido." unless values.is_a?(Hash)

        kind = values.fetch("kind")
        box = values.fetch("box")
        unless OCR::KINDS.key?(kind) && OCR.valid_box?(box)
          raise OCR::Error, "La categoría o el recuadro no es válido."
        end

        id = values["id"]
        if id
          previous = existing.delete(id)
          raise OCR::Conflict, "Una zona cambió. Actualizá la página y volvé a intentar." unless previous

          update_zone(previous, kind, box)
        else
          { "id" => SecureRandom.hex(8), "kind" => kind, "box" => box,
            "source" => "manual", "locked" => true }
        end
      end

      previous_ids = page.zones_in_reading_order.pluck("id")
      surviving_ids = replacement.pluck("id") & previous_ids
      page.manual_order = true if surviving_ids != previous_ids.intersection(surviving_ids)
      page.deleted_boxes += existing.values.pluck("box")
      page.zones = replacement
      page.approved = false
    end
  end

  def review(expected_revision, value)
    edit(expected_revision) { |page| page.assign_review(value) }
  end

  def assign_review(value)
    raise OCR::Error, "Detectá o dibujá las zonas antes de aprobar la página." unless reviewable?

    self.zones = zones_in_reading_order if value
    self.approved = value
    zones.each { |zone| zone["locked"] = true } if value
  end

  def save_text(expected_revision, id, value)
    raise OCR::Error, "La transcripción debe ser texto." unless value.is_a?(String)

    edit(expected_revision) do |page|
      zone = page.zones.find { |entry| entry["id"] == id }
      raise ActiveRecord::RecordNotFound, "La zona ya no existe." unless zone

      zone.merge!("text" => value, "text_source" => "manual", "locked" => true)
    end
  end

  def recognize_text(expected_revision, id, language)
    check_revision!(revision, expected_revision)
    zone = zones.find { |entry| entry["id"] == id }
    raise ActiveRecord::RecordNotFound, "La zona ya no existe." unless zone
    unless %w[title text].include?(zone["kind"])
      raise OCR::Error, "Elegí una zona de texto o título para hacer OCR."
    end

    OCR.validate_language!(language)
    dpi = OCR::PDF::OCR_DPI
    text = project.with_pdf do |pdf|
      image = pdf.render(number, dpi: dpi)
      pdf.text(number, zone, image, language: language, dpi: dpi, force_ocr: true).first
    end
    check_revision!(reload.revision, expected_revision)
    raise OCR::Error, "No se reconoció texto en la zona." if text.blank?

    text
  end

  def cache_text(original, text, source, settings)
    project.with_lock do
      current = project.page_at(number)
      zone = current.zones.find { |entry| entry["id"] == original["id"] }
      unless current.approved? && zone && zone.values_at("kind", "box") == original.values_at("kind", "box")
        raise OCR::Conflict, "La página #{number} cambió durante la exportación. Volvé a revisarla y exportá de nuevo."
      end
      return zone.fetch("text") if zone["text_source"] == "manual"

      zone.merge!("text" => text, "text_source" => source, "text_settings" => settings, "locked" => true)
      current.revision += 1
      current.save!
      project.touch
      text
    end
  end

  def apply_examples(examples)
    original = zones.map do |zone|
      next zone unless zone["source"] == "example" && !zone["locked"]

      zone.except("model_kind", "example_page").merge("kind" => zone.fetch("model_kind"), "source" => "model")
    end
    suggested = examples.propose(original)
    return false if suggested == zones

    update!(zones: suggested, revision: revision + 1)
    true
  end

  def record_detection(proposals, failure)
    self.error = failure
    unless failure
      replacement = merge_detection(proposals)
      self.detected = true
      if replacement != zones
        self.zones = replacement
        self.revision += 1
        self.approved = false
      end
    end
    save!
  end

  private

  def edit(expected_revision)
    project.with_lock do
      page = project.page_at(number)
      check_revision!(page.revision, expected_revision)

      yield page
      page.revision += 1
      page.save!
      project.touch
      page
    end
  end

  def check_revision!(current_revision, expected_revision)
    return if expected_revision == current_revision

    raise OCR::Conflict, "La página cambió. Revisá las zonas actualizadas y volvé a intentar."
  end

  def needs_review?
    return false if approved?
    return true if error

    zones.any? do |zone|
      %w[crop fallback].include?(zone["source"]) ||
        (zone["confidence"] && zone["confidence"] < 0.55) || %w[table code].include?(zone["kind"])
    end || zones.combination(2).any? { |left, right| OCR.overlap(left["box"], right["box"]) > 0.35 }
  end

  def update_zone(previous, kind, box)
    return previous if previous["kind"] == kind && previous["box"] == box

    updated = previous.except("confidence", "model_kind", "example_page")
      .merge("kind" => kind, "box" => box, "locked" => true, "source" => "manual")
    updated["text_source"] == "manual" ? updated : updated.except("text", "text_source", "text_settings")
  end

  def merge_detection(proposals)
    unmatched = zones.dup
    matches = {}
    additions = proposals.filter_map do |proposal|
      box = proposal.fetch("box")
      match = unmatched.max_by { |zone| OCR.overlap(zone.fetch("box"), box) }
      if match && OCR.overlap(match.fetch("box"), box) >= (match["locked"] ? 0.40 : 0.60)
        unmatched.delete(match)
        matches[match["id"]] = match["locked"] ? match : proposal.merge("id" => match["id"])
        next matches[match["id"]]
      end
      next if deleted_boxes.any? { |deleted| OCR.overlap(deleted, box) >= 0.45 }
      next if zones.any? { |zone| zone["locked"] && OCR.overlap(zone.fetch("box"), box) >= 0.40 }

      proposal.merge("id" => SecureRandom.hex(8))
    end

    return additions + unmatched.select { |zone| zone["locked"] } unless manual_order? || approved?

    retained = zones.filter_map { |zone| matches[zone["id"]] || (zone if zone["locked"]) }
    retained + additions.reject { |zone| retained.any? { |old| old["id"] == zone["id"] } }
  end
end
