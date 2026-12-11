class DetectPagesJob < ApplicationJob
  def self.enqueue_pending(recovering: false)
    # One claimed execution covers one page. New work can reserve the next pass.
    OCR::JobQueue.enqueue_once(self, include_claimed: recovering) { Project.running.exists? }
  end

  def perform
    project = nil
    OCR::Detection.with_lock do
      project = Project.running.first
      return unless project

      number, generation = project.start_detection
      if number
        proposals, failure = detect(project, number)
        project.finish_detection(number, generation, proposals: proposals, error: failure)
      end
    end
  rescue ActiveRecord::RecordNotFound
    # Deleting a project may remove it while inference is running.
  ensure
    self.class.enqueue_pending if project
  end

  private

  def detect(project, number)
    [OCR::Detection.detect_page(project, number), nil]
  rescue ActiveRecord::RecordNotFound
    raise
  rescue StandardError => error
    Rails.logger.warn("Detección de página #{number}: #{error.full_message}")
    [nil, error.is_a?(OCR::Error) ? error.message : "Falló el detector. Revisá el registro del editor."]
  end
end
