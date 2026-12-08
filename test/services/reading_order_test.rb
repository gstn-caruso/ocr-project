require "test_helper"

class ReadingOrderTest < ActiveSupport::TestCase
  test "reads three columns completely before moving past a spanning heading" do
    title = zone("title", [0.08, 0.06, 0.91, 0.13], kind: "title")
    divider = zone("divider", [0.08, 0.49, 0.91, 0.54], kind: "title")
    left_top = zone("left-top", [0.08, 0.19, 0.32, 0.28])
    left_bottom = zone("left-bottom", [0.08, 0.30, 0.32, 0.44])
    middle_top = zone("middle-top", [0.36, 0.18, 0.58, 0.28])
    middle_bottom = zone("middle-bottom", [0.36, 0.31, 0.58, 0.46])
    right = zone("right", [0.64, 0.18, 0.90, 0.44])
    next_left = zone("next-left", [0.08, 0.59, 0.58, 0.85])
    next_right = zone("next-right", [0.64, 0.57, 0.90, 0.86])
    source = [title, middle_top, right, left_bottom, left_top, middle_bottom,
      divider, next_right, next_left]

    assert_equal [title, left_top, left_bottom, middle_top, middle_bottom, right,
      divider, next_left, next_right], OCR::ReadingOrder.sort(source)
  end

  test "places a bottom-right signature after all paragraphs in the main column" do
    first = zone("first", [0.13, 0.18, 0.68, 0.37])
    second = zone("second", [0.13, 0.38, 0.68, 0.70])
    third = zone("third", [0.13, 0.71, 0.68, 0.90])
    signature = zone("signature", [0.71, 0.82, 0.94, 0.90])
    number = zone("number", [0.92, 0.94, 0.97, 0.98], kind: "number")

    assert_equal [first, second, third, signature, number],
      OCR::ReadingOrder.sort([first, second, signature, third, number])
  end

  test "keeps the model order when separated blocks do not run in parallel" do
    caption = zone("caption", [0.58, 0.63, 0.90, 0.76])
    text = zone("text", [0.08, 0.20, 0.49, 0.61])
    number = zone("number", [0.88, 0.55, 0.92, 0.59], kind: "number")
    zones = [text, caption, number]

    assert_equal zones, OCR::ReadingOrder.sort(zones)
  end

  private

  def zone(id, box, kind: "text")
    { "id" => id, "kind" => kind, "box" => box }
  end
end
