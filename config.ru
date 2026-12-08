require_relative "lib/ocr/pdf"
require_relative "lib/ocr/layout"
require_relative "lib/ocr/examples"
require_relative "lib/ocr/project"
require_relative "lib/ocr/markdown"
require_relative "lib/ocr/web"

model = ENV.fetch("OCR_MODEL", File.join(__dir__, "models", "layout.onnx"))
data = ENV.fetch("OCR_DATA_DIR", File.join(__dir__, "projects"))
workspace = OCR::Workspace.new(data, OCR::Layout.new(model))
run OCR::Web.new(workspace, File.join(__dir__, "public"))
