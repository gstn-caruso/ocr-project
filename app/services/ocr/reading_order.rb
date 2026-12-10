module OCR
  module ReadingOrder
    MAX_ROW_TOP_OFFSET = 0.025
    MIN_GUTTER = 0.01

    ColumnSplit = Data.define(:start, :length, :left, :right) do
      def priority
        gutter_left = left.map { |zone| zone.fetch("box")[2] }.max
        gutter_right = right.map { |zone| zone.fetch("box")[0] }.min
        [left.size + right.size, gutter_right - gutter_left]
      end
    end

    class << self
      def sort(zones)
        return zones if zones.size < 2

        groups = zones.group_by do |zone|
          case zone["kind"]
          when "header" then :header
          when "footer" then :footer
          when "number"
            _, top, _, bottom = zone.fetch("box")
            (top + bottom) / 2.0 < 0.5 ? :header : :footer
          else :body
          end
        end
        sort_rows(groups.fetch(:header, [])) + sort_body(groups.fetch(:body, [])) +
          sort_rows(groups.fetch(:footer, []))
      end

      private

      def sort_body(zones)
        return zones if zones.size < 2

        bands = horizontal_bands(zones)
        split = best_column_split(bands)
        return sort_rows(zones) unless split

        before = bands.take(split.start).flatten(1)
        after = bands.drop(split.start + split.length).flatten(1)
        sort_body(before) + sort_body(split.left) + sort_body(split.right) + sort_body(after)
      end

      # A horizontal band ends where a line across the page can pass between boxes.
      def horizontal_bands(zones)
        bands = []
        band_bottom = nil
        zones.sort_by { |zone| zone.fetch("box")[1] }.each do |zone|
          _, top, _, bottom = zone.fetch("box")
          if band_bottom.nil? || top >= band_bottom
            bands << []
            band_bottom = bottom
          end
          bands.last << zone
          band_bottom = [band_bottom, bottom].max
        end
        bands
      end

      def best_column_split(bands)
        return if bands.all?(&:one?)

        # Only a box's right edge can be the left boundary of a maximal gutter.
        edges = bands.flatten(1).map { |zone| zone.fetch("box")[2] }.uniq.sort
        edges.filter_map do |edge|
          column_splits(bands, edge).max_by(&:priority)
        end.max_by(&:priority)
      end

      def column_splits(bands, edge)
        runs = bands.chunk do |band|
          band.all? do |zone|
            left, _, right = zone.fetch("box")
            right <= edge || left >= edge + MIN_GUTTER
          end
        end

        next_band = 0
        runs.filter_map do |clear, run|
          start = next_band
          next_band += run.size
          next unless clear && run.any? { |band| straddles_gutter?(band, edge) }

          left, right = run.flatten(1).partition { |zone| zone.fetch("box")[2] <= edge }
          ColumnSplit.new(start, run.size, left, right)
        end
      end

      # Both sides must occupy the same band. Two isolated, diagonally placed
      # paragraphs still read from top to bottom.
      def straddles_gutter?(band, edge)
        band.any? { |zone| zone.fetch("box")[2] <= edge } &&
          band.any? { |zone| zone.fetch("box")[0] > edge }
      end

      def sort_rows(zones)
        top_to_bottom = zones.sort_by.with_index do |zone, index|
          left, top = zone.fetch("box")
          [top, left, index]
        end

        rows = []
        top_to_bottom.each do |zone|
          row = rows.last
          if row && fits_row?(zone, row)
            row << zone
          else
            rows << [zone]
          end
        end
        rows.flat_map { |row| row.sort_by { |zone| zone.fetch("box").first } }
      end

      def fits_row?(zone, row)
        left, top, right, bottom = zone.fetch("box")
        _, row_top, _, row_bottom = row.first.fetch("box")
        # Compare with where the row starts so a tall box cannot pull in lower rows.
        shorter_height = [bottom - top, row_bottom - row_top].min
        return false if top - row_top > [MAX_ROW_TOP_OFFSET, shorter_height / 2.0].min

        row.none? do |other|
          other_left, _, other_right = other.fetch("box")
          left < other_right && other_left < right
        end
      end
    end
  end
end
