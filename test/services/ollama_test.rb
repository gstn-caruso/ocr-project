require "test_helper"

class OllamaTest < ActiveSupport::TestCase
  test "a code draft removes the model's Markdown wrapper and keeps the code" do
    engine = OCR::Ollama.new(model: "glm-ocr:q8_0")
    code = "{\n    | upcTemp |\n    upcTemp ← arg1 < arg2.\n    ↑ upcTemp\n}"
    wrapped = "```c\n#{code}\n```"
    engine.define_singleton_method(:send_request) do |request, read_timeout:|
      if request.path == "/api/tags"
        { "models" => [{ "name" => "glm-ocr:q8_0", "size" => 1819234917, "capabilities" => ["vision"] }] }
      else
        { "done" => true, "done_reason" => "stop", "response" => wrapped }
      end
    end

    assert_equal code, engine.transcribe("fixture", code: true)
    assert_equal wrapped, engine.transcribe("fixture")
  end
end
