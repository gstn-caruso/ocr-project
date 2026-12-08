require "onnxruntime"

module OCR
  KINDS = {
    "title" => "Título", "text" => "Texto", "code" => "Código",
    "table" => "Tabla", "figure" => "Figura", "caption" => "Epígrafe",
    "formula" => "Fórmula", "footnote" => "Nota al pie", "header" => "Encabezado",
    "footer" => "Pie de página", "number" => "Número de página", "ignore" => "Omitir"
  }.freeze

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

  class Layout
    SIZE = 800
    KINDS_BY_MODEL = %w[
      text code text figure text formula title caption footer footer footnote
      formula header header figure formula number title text text
      figure table text text footnote
    ].freeze

    def initialize(path)
      @path = path
    end

    def detect(png)
      width, height = PDF.dimensions(png)
      image = page_tensor(png)
      zones = detect_regions(image, width, height)
      return zones unless zones.empty?

      bounds = content_bounds(image)
      return [] unless bounds

      recover_regions(png, bounds, width, height)
    end

    private

    def detect_regions(image, width, height)
      inputs = {
        "im_shape" => [[SIZE.to_f, SIZE.to_f]],
        "scale_factor" => [[SIZE.to_f / height, SIZE.to_f / width]],
        "image" => [image]
      }
      rows = model.predict(inputs, output_names: ["fetch_name_0"]).fetch("fetch_name_0")
      zones = rows.filter_map do |label, score, x, y, right, bottom, order|
        next unless label.to_i.between?(0, KINDS_BY_MODEL.length - 1) && score >= 0.30
        box = [x / width, y / height, right / width, bottom / height].map { |n| n.clamp(0.0, 1.0) }
        next unless OCR.valid_box?(box)
        {
          "kind" => KINDS_BY_MODEL.fetch(label.to_i), "box" => box,
          "confidence" => score.round(3), "order" => order.to_i, "source" => "model"
        }
      end
      deduplicate(zones).sort_by { |zone| [zone["order"], zone["box"][1], zone["box"][0]] }
    end

    def content_bounds(image)
      rows = Array.new(SIZE, 0)
      columns = Array.new(SIZE, 0)
      red, green, blue = image
      SIZE.times do |y|
        r, g, b = red.fetch(y), green.fetch(y), blue.fetch(y)
        SIZE.times do |x|
          next if r[x] + g[x] + b[x] >= 2.5
          rows[y] += 1
          columns[x] += 1
        end
      end
      return if rows.count { |count| count >= 5 } < 6 || columns.count { |count| count >= 5 } < 6

      left = columns.index { |count| count >= 5 }
      right = columns.rindex { |count| count >= 5 }
      top = rows.index { |count| count >= 5 }
      bottom = rows.rindex { |count| count >= 5 }
      padding = 24
      [left - padding, top - padding, right + padding + 1, bottom + padding + 1]
        .map { |position| position.fdiv(SIZE).clamp(0, 1) }
    end

    def recover_regions(png, bounds, width, height)
      x, y, crop_width, crop_height = PDF.pixels(bounds, width, height)
      cropped = PDF.crop(png, bounds)
      zones = detect_regions(page_tensor(cropped), crop_width, crop_height)
      return [{ "kind" => "text", "box" => bounds, "source" => "fallback" }] if zones.empty?

      zones.map do |zone|
        left, top, right, bottom = zone.fetch("box")
        box = [(x + left * crop_width) / width, (y + top * crop_height) / height,
          (x + right * crop_width) / width, (y + bottom * crop_height) / height]
        zone.merge("box" => box, "source" => "crop")
      end
    end

    def model
      raise Error, "Instalá el detector con ./bin/setup." unless File.file?(@path)
      @model ||= OnnxRuntime::Model.new(@path, providers: ["CPUExecutionProvider"],
        intra_op_num_threads: 6)
    end

    def page_tensor(png)
      pixels = OCR.run("ffmpeg", "-v", "error", "-threads", "1", "-i", "pipe:0",
        "-vf", "scale=#{SIZE}:#{SIZE}:flags=bicubic", "-frames:v", "1",
        "-threads", "1", "-f", "rawvideo", "-pix_fmt", "rgb24", "pipe:1", input: png)
      raise Error, "La imagen de la página tiene un tamaño inesperado." unless pixels.bytesize == SIZE * SIZE * 3

      channels = Array.new(3) { Array.new(SIZE * SIZE) }
      pixels.each_byte.with_index do |value, index|
        channels[index % 3][index / 3] = value / 255.0
      end
      channels.map { |channel| channel.each_slice(SIZE).to_a }
    end

    def deduplicate(zones)
      zones.sort_by { |zone| -zone["confidence"] }.each_with_object([]) do |zone, chosen|
        duplicate = chosen.any? do |other|
          same_type = other["kind"] == zone["kind"]
          OCR.overlap(other["box"], zone["box"]) >= (same_type ? 0.73 : 0.90)
        end
        chosen << zone unless duplicate
      end
    end
  end
end
