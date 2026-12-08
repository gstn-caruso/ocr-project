module OCR
  class Examples
    RELIABLE = 0.65
    MINIMUM_OVERLAP = 0.55

    def initialize(examples)
      @examples = examples
    end

    def propose(zones)
      candidates = @examples.filter_map do |number, example|
        positions = pair(zones, example)
        anchors = positions.count do |target, origin|
          zone = zones[target]
          zone["kind"] == example[origin]["kind"] &&
            (zone["locked"] || zone.fetch("confidence", 0) >= RELIABLE)
        end
        next if anchors < 2 || positions.size < [zones.size, example.size].min * 0.6

        [number.to_i, example, positions]
      end
      return zones if candidates.empty?

      zones.each_with_index.map do |zone, index|
        next zone if zone["locked"] || zone.fetch("confidence", 0) >= RELIABLE

        suggestions = candidates.filter_map do |number, example, positions|
          from = positions[index]
          [number, example[from]["kind"]] if from
        end
        kinds = suggestions.map(&:last).uniq
        next zone unless kinds.one? && kinds.first != zone["kind"]

        zone.merge("kind" => kinds.first, "model_kind" => zone.fetch("model_kind", zone["kind"]),
          "source" => "example", "example_page" => suggestions.first.first)
      end
    end

    private

    def pair(zones, example)
      possibilities = zones.each_with_index.flat_map do |zone, target|
        example.each_with_index.filter_map do |origin, index|
          overlap = OCR.overlap(zone.fetch("box"), origin.fetch("box"))
          [overlap, target, index] if overlap >= MINIMUM_OVERLAP
        end
      end
      seen = {}
      possibilities.sort_by { |overlap, _, _| -overlap }.each_with_object({}) do |(_, target, origin), pairs|
        next if pairs.key?(target) || seen[origin]

        pairs[target] = origin
        seen[origin] = true
      end
    end
  end
end
