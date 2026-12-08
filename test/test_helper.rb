ENV["RAILS_ENV"] ||= "test"
require_relative "../config/environment"
require "rails/test_help"
require "tempfile"

module PdfTestFile
  def with_pdf
    first_page = "BT /F1 22 Tf 40 290 Td (Mesa OCR prueba) Tj ET"
    second_page = "BT /F1 22 Tf 40 290 Td (Segunda pagina) Tj ET"
    objects = [
      "<< /Type /Catalog /Pages 2 0 R >>",
      "<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 >>",
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 350 350] /Resources << /Font << /F1 7 0 R >> >> /Contents 5 0 R >>",
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 350 350] /Resources << /Font << /F1 7 0 R >> >> /Contents 6 0 R >>",
      "<< /Length #{first_page.bytesize} >>\nstream\n#{first_page}\nendstream",
      "<< /Length #{second_page.bytesize} >>\nstream\n#{second_page}\nendstream",
      "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"
    ]
    pdf = +"%PDF-1.4\n"
    offsets = objects.each_with_index.map do |object, index|
      offset = pdf.bytesize
      pdf << "#{index + 1} 0 obj\n#{object}\nendobj\n"
      offset
    end
    cross_reference = pdf.bytesize
    pdf << "xref\n0 #{offsets.length + 1}\n0000000000 65535 f \n"
    offsets.each { |offset| pdf << format("%010d 00000 n \n", offset) }
    pdf << "trailer\n<< /Root 1 0 R /Size #{offsets.length + 1} >>\nstartxref\n#{cross_reference}\n%%EOF\n"

    Tempfile.create(["mesa-ocr-test", ".pdf"], binmode: true) do |file|
      file.write(pdf)
      file.rewind
      yield file
    end
  end
end
