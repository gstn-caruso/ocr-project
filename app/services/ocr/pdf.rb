module OCR
  class PDF
    VIEW_SIZE = "1450"
    OCR_DPI = 300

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

    def self.recognize_crop(crop, language:, dpi:, code: false)
      output = OCR.run("tesseract", "stdin", "stdout", *OCR.tesseract_model_options(language), "-l", language, "--dpi", dpi.to_s,
        "--psm", "6", "-c", "preserve_interword_spaces=#{code ? 1 : 0}", input: crop)
      clean = output.force_encoding(Encoding::UTF_8).scrub
      code ? clean.rstrip : clean.strip
    end
  end
end
