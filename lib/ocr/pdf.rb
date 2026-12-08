require "open3"
require "tempfile"
require "fileutils"

module OCR
  class Error < StandardError; end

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

  class PDF
    VIEW_SIZE = "1450"

    def initialize(path)
      @path = path
    end

    def page_count
      result = OCR.run("pdfinfo", @path)
      count = result[/^Pages:\s+(\d+)/, 1].to_i
      raise Error, "El PDF no tiene páginas que se puedan abrir." unless count.positive?
      count
    end

    def render(page, size: VIEW_SIZE, dpi: nil)
      scale = dpi ? ["-r", dpi.to_s] : ["-scale-to", size]
      OCR.run("pdftoppm", "-f", page.to_s, "-l", page.to_s, "-singlefile",
        "-cropbox", "-png", *scale, @path)
    end

    def self.dimensions(png)
      png.byteslice(16, 8).unpack("N2")
    end

    def self.crop(png, box)
      width, height = dimensions(png)
      x, y, crop_width, crop_height = pixels(box, width, height)
      OCR.run("ffmpeg", "-v", "error", "-threads", "1", "-i", "pipe:0",
        "-vf", "crop=#{crop_width}:#{crop_height}:#{x}:#{y}:exact=1",
        "-frames:v", "1", "-threads", "1", "-f", "image2pipe", "-c:v", "png", "pipe:1",
        input: png)
    end

    def self.pixels(box, width, height)
      left, top, right, bottom = box
      x = (left * width).floor.clamp(0, width - 1)
      y = (top * height).floor.clamp(0, height - 1)
      x_end = (right * width).ceil.clamp(x + 1, width)
      y_end = (bottom * height).ceil.clamp(y + 1, height)
      [x, y, x_end - x, y_end - y]
    end

    def text(page, zone, image, language:, dpi:, force_ocr: false)
      code = zone.fetch("kind") == "code"
      width, height = self.class.dimensions(image)
      if !force_ocr && !code
        x, y, crop_width, crop_height = self.class.pixels(zone.fetch("box"), width, height)
        digital = OCR.run("pdftotext", "-f", page.to_s, "-l", page.to_s, "-r", dpi.to_s,
          "-x", x.to_s, "-y", y.to_s, "-W", crop_width.to_s, "-H", crop_height.to_s,
          "-cropbox", "-layout", "-nopgbrk", @path, "-").force_encoding(Encoding::UTF_8).scrub.strip
        return [digital, "pdf"] if digital.match?(/[[:alnum:]]/) && !digital.include?("�")
      end

      crop = self.class.crop(image, zone.fetch("box"))
      output = OCR.run("tesseract", "stdin", "stdout", "-l", language, "--dpi", dpi.to_s,
        "--psm", "6", "-c", "preserve_interword_spaces=#{code ? 1 : 0}", input: crop)
      clean = output.force_encoding(Encoding::UTF_8).scrub
      [code ? clean.rstrip : clean.strip, "ocr"]
    end
  end
end
