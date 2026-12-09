class Project < ApplicationRecord
  has_many :pages, dependent: :delete_all
  has_many :page_examples, dependent: :delete_all
  has_many :ocr_tasks, dependent: :delete_all
  has_one_attached :source_pdf

  validates :fingerprint, format: { with: /\A[a-f0-9]{64}\z/ }
  validates :name, presence: true
  validates :total, numericality: { only_integer: true, greater_than: 0 }

  scope :running, -> { where(mode: "running").order(detection_priority_at: :desc, id: :asc) }

  def to_param
    fingerprint
  end

  def summary
    status_counts = pages.group(:detected, :approved).count
    {
      id: fingerprint, name: name, total: total, last_page: last_page,
      mode: mode, updated_at: updated_at.utc.iso8601, pending: detection_queue.length, queued_pages: detection_queue,
      detected: status_counts.sum { |(detected, _), count| detected ? count : 0 },
      reviewed: status_counts.sum { |(_, approved), count| approved ? count : 0 },
      errors: pages.where.not(error: nil).count, examples: page_examples.count
    }.stringify_keys
  end

  def page_index
    pages.select(:id, :number, :detected, :approved, :error, :zones).to_h do |page|
      [page.number.to_s, page.index_entry]
    end
  end

  def export_tasks
    ocr_tasks.where(kind: "export").order(id: :desc).limit(20)
  end

  def page_at(number)
    validate_page!(number)
    pages.find_or_initialize_by(number: number)
  end

  def focus_page(number)
    with_lock do
      validate_page!(number)
      if last_page != number
        update!(last_page: number, detection_priority_at: Time.current)
      elsif mode == "running"
        update_columns(detection_priority_at: Time.current)
      end
    end
  end

  def enqueue_detection(scope, current)
    with_lock do
      validate_page!(current)
      numbers = case scope
      when "page" then [current]
      when "pending" then (1..total).to_a - pages.where(detected: true).pluck(:number)
      when "book" then (1..total).to_a
      else raise OCR::Error, "Elegí las páginas que quieras detectar."
      end
      queue = detection_queue | numbers
      if queue.any?
        task = detection_task
        task.update!(total: task.total + queue.length - detection_queue.length,
          status: task.status == "running" ? "running" : "queued")
      end
      update!(last_page: current, detection_queue: queue, mode: queue.empty? ? "idle" : "running",
        detection_priority_at: Time.current)
    end
  end

  def control_detection(action)
    with_lock do
      case action
      when "pause"
        if detection_queue.any?
          detection_task.update!(status: "paused")
          update!(mode: "paused")
        end
      when "resume"
        if detection_queue.any?
          detection_task.update!(status: "queued")
          update!(mode: "running", detection_priority_at: Time.current)
        end
      when "cancel"
        detection_task.update!(status: "cancelled") if detection_queue.any?
        update!(mode: "idle", detection_queue: [], detection_generation: detection_generation + 1)
      else
        raise OCR::Error, "Acción desconocida."
      end
    end
  end

  def next_detection
    [detection_queue.include?(last_page) ? last_page : detection_queue.first, detection_generation]
  end

  def track_pending_detection
    with_lock do
      next if detection_queue.empty?

      detection_task.update!(status: mode == "paused" ? "paused" : "queued", page_number: nil)
    end
  end

  def start_detection
    with_lock do
      next unless mode == "running" && detection_queue.any?

      number, generation = next_detection
      detection_task.update!(status: "running", page_number: number)
      [number, generation]
    end
  end

  def finish_detection(number, generation, proposals: nil, error: nil)
    with_lock do
      return unless generation == detection_generation && detection_queue.include?(number)

      store_detection(page_at(number), proposals, error)
    end
  end

  def missing_layout_pages(page_numbers)
    with_layout = pages.where(number: page_numbers).select(:number, :detected, :zones)
      .filter_map { |page| page.number if page.reviewable? }
    page_numbers.to_a - with_layout
  end

  def finish_missing_layout(number, proposals)
    with_lock do
      page = page_at(number)
      store_detection(page, proposals, nil) unless page.reviewable?
    end
  end

  def save_example(number)
    with_lock do
      page = page_at(number)
      unless page.approved? && page.zones.any?
        raise OCR::Error, "Revisá la página antes de guardarla como ejemplo."
      end

      example = page_examples.find_or_initialize_by(number: number)
      example.update!(zones: page.zones.map { |zone| zone.slice("kind", "box") })
      touch
    end
  end

  def apply_examples
    with_lock do
      examples = OCR::Examples.new(page_examples.pluck(:number, :zones).to_h.stringify_keys)
      changed = pages.where(detected: true, approved: false).count do |page|
        page.apply_examples(examples)
      end
      touch if changed.positive?
      changed
    end
  end

  def approve_pending_pages(unreviewed_count:, reviewable_count:, page_numbers: 1..total)
    with_lock do
      check_unreviewed_count!(unreviewed_count, page_numbers: page_numbers)
      reviewable = pages.where(number: page_numbers, approved: false).select(&:reviewable?)
      if reviewable_count != reviewable.size
        raise OCR::Conflict, "Cambió la cantidad de páginas pendientes. Revisá el nuevo recuento antes de confirmar."
      end

      reviewable.each do |page|
        page.assign_review(true)
        page.revision += 1
        page.save!
      end
      touch if reviewable.any?
      reviewable.size
    end
  end

  def check_unreviewed_count!(count, page_numbers:)
    return if count == page_numbers.size - pages.where(number: page_numbers, approved: true).count

    raise OCR::Conflict, "Cambió la cantidad de páginas pendientes. Revisá el nuevo recuento antes de confirmar."
  end

  def with_pdf
    source_pdf.open { |file| yield OCR::PDF.new(file.path) }
  end

  private

  def detection_task
    ocr_tasks.active.find_by(kind: "detect") ||
      ocr_tasks.create!(kind: "detect", total: detection_queue.length, settings: {})
  end

  def store_detection(page, proposals, error)
    was_queued = detection_queue.include?(page.number)
    task = detection_task if was_queued
    page.record_detection(proposals, error)
    queue = detection_queue - [page.number]
    update!(detection_queue: queue, mode: queue.empty? ? "idle" : mode, updated_at: Time.current)
    return unless task

    failures = task.result.to_h.fetch("failed_pages", [])
    failures += [page.number] if error
    status = if queue.empty?
      failures.empty? ? "completed" : "failed"
    else
      mode == "paused" ? "paused" : "queued"
    end
    task.update!(status: status, processed: task.processed + 1, page_number: nil,
      result: { failed_pages: failures })
  end

  def validate_page!(number)
    raise ActiveRecord::RecordNotFound, "La página no existe." unless number.between?(1, total)
  end
end
