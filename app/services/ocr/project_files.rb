require "tmpdir"

module OCR
  class ProjectFiles
    def self.directory
      Rails.configuration.x.ocr.data_directory
    end

    def self.lock(name)
      locks = directory.join(".locks")
      FileUtils.mkdir_p(locks)
      File.open(locks.join(name), File::RDWR | File::CREAT, 0o600)
    end

    def self.delete_projects(fingerprints)
      locks = []
      projects = Project.where(fingerprint: fingerprints).order(:fingerprint).to_a
      projects.each do |project|
        lock = self.lock(project.fingerprint)
        locks << lock
        unless lock.flock(File::LOCK_EX | File::LOCK_NB)
          raise Conflict, "Esperá a que termine la exportación de «#{project.name}» para eliminarlo."
        end
      end

      Dir.mktmpdir(".delete-", directory) do |staging|
        moved = {}
        begin
          Project.transaction do
            projects.each do |project|
              project.reload
              source = new(project).path
              if source.directory?
                destination = File.join(staging, project.fingerprint)
                File.rename(source, destination)
                moved[source] = destination
              end
              project.destroy!
            end
          end
        rescue StandardError
          moved.each { |source, destination| File.rename(destination, source) }
          raise
        end
      end
      projects.length
    ensure
      locks&.each(&:close)
    end

    def initialize(project)
      @project = project
    end

    def path
      self.class.directory.join(@project.fingerprint)
    end

    def exports
      path.join("exports")
    end

    def with_export_lock
      lock = self.class.lock(@project.fingerprint)
      lock.flock(File::LOCK_EX)
      @project.reload
      yield
    ensure
      lock&.close
    end

    def page_image(number)
      @project.page_at(number)
      image = path.join("views", "#{number}.png")
      return image.binread if image.file?

      contents = @project.with_pdf { |pdf| pdf.render(number) }
      @project.with_lock do
        FileUtils.mkdir_p(image.dirname)
        File.atomic_write(image) { |file| file.binmode.write(contents) } unless image.file?
      end
      contents
    end
  end
end
