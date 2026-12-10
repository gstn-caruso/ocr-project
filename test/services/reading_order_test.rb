require "test_helper"

class ReadingOrderTest < ActiveSupport::TestCase
  test "reads down all three columns before continuing past a shared heading" do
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

  test "keeps the abstract and its notes in the left column and the multipart footer together" do
    expected = [
      zone("paper-title", [0.20, 0.03, 0.80, 0.09], kind: "title"),
      zone("left-authors", [0.17, 0.11, 0.37, 0.17]),
      zone("left-affiliation", [0.10, 0.18, 0.43, 0.26]),
      zone("abstract", [0.20, 0.28, 0.33, 0.31], kind: "title"),
      zone("abstract-text", [0.06, 0.32, 0.47, 0.58]),
      zone("note-1", [0.07, 0.67, 0.47, 0.70], kind: "footnote"),
      zone("note-2", [0.07, 0.71, 0.47, 0.75], kind: "footnote"),
      zone("note-3", [0.07, 0.76, 0.45, 0.82], kind: "footnote"),
      zone("note-4", [0.07, 0.83, 0.44, 0.84], kind: "footnote"),
      zone("right-author", [0.60, 0.15, 0.81, 0.17]),
      zone("right-affiliation", [0.63, 0.18, 0.78, 0.25]),
      zone("introduction", [0.62, 0.28, 0.80, 0.31], kind: "title"),
      zone("intro-text", [0.51, 0.32, 0.91, 0.56]),
      zone("intro-continued", [0.50, 0.57, 0.91, 0.81]),
      zone("page-number", [0.11, 0.924, 0.13, 0.938], kind: "number"),
      zone("journal", [0.45, 0.922, 0.60, 0.936], kind: "footer"),
      zone("date", [0.81, 0.921, 0.94, 0.935], kind: "footer"),
      zone("footer-second-line", [0.01, 0.96, 0.20, 0.98], kind: "footer")
    ]

    assert_equal expected, OCR::ReadingOrder.sort(expected.reverse)
  end

  test "groups page margins even when a column extends to the height of the footer" do
    header = zone("running-title", [0.08, 0.04, 0.56, 0.07], kind: "header")
    number = zone("page-number", [0.85, 0.038, 0.89, 0.067], kind: "number")
    left = zone("left", [0.08, 0.14, 0.48, 0.80])
    right = zone("right", [0.52, 0.12, 0.92, 0.94])
    folio = zone("folio", [0.08, 0.91, 0.18, 0.94], kind: "footer")
    imprint = zone("imprint", [0.32, 0.91, 0.47, 0.94], kind: "footer")

    expected = [header, number, left, right, folio, imprint]
    assert_equal expected, OCR::ReadingOrder.sort(expected.reverse)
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

  test "reads separated blocks from top to bottom regardless of their horizontal position" do
    upper = zone("upper", [0.58, 0.20, 0.90, 0.28])
    lower = zone("lower", [0.08, 0.31, 0.49, 0.61])

    assert_equal [upper, lower], OCR::ReadingOrder.sort([lower, upper])
  end

  private

  def zone(id, box, kind: "text")
    { "id" => id, "kind" => kind, "box" => box }
  end
end
