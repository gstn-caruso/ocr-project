require "open3"

module OCR
  KINDS = {
    "title" => "Título", "text" => "Texto", "code" => "Código",
    "table" => "Tabla", "figure" => "Figura", "caption" => "Epígrafe",
    "formula" => "Fórmula", "footnote" => "Nota al pie", "header" => "Encabezado",
    "footer" => "Pie de página", "number" => "Número de página", "ignore" => "Omitir"
  }.freeze
  RECOGNIZABLE_KINDS = %w[title text code].freeze

  def self.valid_box?(box)
    box.is_a?(Array) && box.size == 4 &&
      box.all? { |number| number.is_a?(Numeric) && number.finite? && number.between?(0, 1) } &&
      box[2] - box[0] >= 0.002 && box[3] - box[1] >= 0.002
  end

  def self.overlap(first, second)
    width = [[first[2], second[2]].min - [first[0], second[0]].max, 0].max
    height = [[first[3], second[3]].min - [first[1], second[1]].max, 0].max
    intersection = width * height
    areas = [first, second].map { |box| (box[2] - box[0]) * (box[3] - box[1]) }
    intersection / (areas.sum - intersection)
  end

  def self.languages
    installed = run("tesseract", "--list-langs").lines.drop(1).map(&:strip)
    local = tessdata_directory.glob("*.traineddata").map { |file| file.basename(".traineddata").to_s }
    (installed | local).reject { |language| language == "osd" || language.empty? }.sort
  end

  def self.validate_language!(language)
    raise Error, "El idioma de OCR no está instalado." unless languages.include?(language)
  end

  def self.tesseract_model_options(language)
    directory = tessdata_directory
    directory.join("#{language}.traineddata").file? ? ["--tessdata-dir", directory.to_s] : []
  end

  def self.tessdata_directory
    Rails.root.join("models/tessdata")
  end

  def self.run(*arguments, input: nil)
    options = { binmode: true }
    options[:stdin_data] = input if input
    output, error, status = Open3.capture3(*arguments, **options)
    unless status.success?
      detail = error.force_encoding(Encoding::UTF_8).scrub.lines.first.to_s.strip
      raise Error, [arguments.first, detail].reject(&:empty?).join(" · ")
    end
    output
  rescue Errno::ENOENT
    raise Error, "Falta instalar #{arguments.first}."
  end
end
