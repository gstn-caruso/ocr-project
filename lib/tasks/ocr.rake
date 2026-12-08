namespace :ocr do
  desc "Import existing Mesa OCR projects from projects/ or OCR_DATA_DIR"
  task import_legacy: :environment do
    OCR::ProjectFiles.directory.glob("*/project.json").sort.each do |state_file|
      next unless state_file.dirname.basename.to_s.match?(/\A[a-f0-9]{64}\z/)

      state = JSON.parse(state_file.read)
      unless state_file.dirname.basename.to_s == state.fetch("id")
        abort "El identificador de #{state_file} no coincide con su carpeta."
      end

      File.open(state_file.dirname.join("source.pdf"), "rb") do |pdf|
        OCR::ProjectImport.new(pdf, "#{state.fetch('name')}.pdf").call(legacy: state)
      end
    end
  end
end
