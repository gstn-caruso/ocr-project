module OCR
  module ReadingOrder
    MIN_GUTTER = 0.015
    VERTICAL_TOLERANCE = 0.005
    MIN_SHARED_HEIGHT_FRACTION = 0.20
    MARGIN_KINDS = %w[header footer footnote number ignore].freeze

    Region = Struct.new(:zone, :index, :left, :top, :right, :bottom) do
      def center_y
        (top + bottom) / 2.0
      end
    end

    class << self
      def sort(zones)
        return zones if zones.size < 2

        regions = zones.each_with_index.map do |zone, index|
          Region.new(zone, index, *zone.fetch("box"))
        end
        (split_columns(regions) || regions).map(&:zone)
      end

      private

      def split_columns(regions)
        edges = regions.flat_map { |region| [region.left, region.right] }.uniq.sort
        gutters = edges.each_cons(2).select { |left, right| right - left >= MIN_GUTTER }
        gutters.sort_by { |left, right| left - right }.each do |start, finish|
          left, rest = regions.partition { |region| region.right <= start }
          right, spanning = rest.partition { |region| region.left >= finish }
          next unless parallel?(left, right)

          # A spanning zone can separate sections when it leaves both columns clear.
          sides = left + right
          crosses_column = spanning.any? do |divider|
            sides.any? { |side| vertical_overlap(divider, side) > VERTICAL_TOLERANCE }
          end
          next if crosses_column

          return order_sections(regions, spanning, start)
        end
        nil
      end

      def order_sections(regions, spanning, gutter_start)
        remaining = regions - spanning
        ordered = []
        spanning.sort_by { |region| [region.top, region.index] }.each do |divider|
          before, remaining = remaining.partition { |region| region.center_y < divider.center_y }
          ordered.concat(order_section(before, gutter_start))
          ordered << divider
        end
        ordered.concat(order_section(remaining, gutter_start))
      end

      def order_section(regions, gutter_start)
        left, right = regions.partition { |region| region.right <= gutter_start }
        return regions unless parallel?(left, right)

        order_column(left) + order_column(right)
      end

      def order_column(regions)
        split_columns(regions) || regions.sort_by { |region| [region.top, region.index] }
      end

      def parallel?(left, right)
        left.any? do |first|
          next false if MARGIN_KINDS.include?(first.zone["kind"])

          right.any? do |second|
            next false if MARGIN_KINDS.include?(second.zone["kind"])

            shorter_height = [first.bottom - first.top, second.bottom - second.top].min
            overlap = vertical_overlap(first, second)
            overlap >= VERTICAL_TOLERANCE && overlap >= shorter_height * MIN_SHARED_HEIGHT_FRACTION
          end
        end
      end

      def vertical_overlap(first, second)
        [first.bottom, second.bottom].min - [first.top, second.top].max
      end
    end
  end
end
