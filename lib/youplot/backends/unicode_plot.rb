# frozen_string_literal: true

# UnicodePlot - Plot your data by Unicode characters
# https://github.com/red-data-tools/unicode_plot.rb

require_relative '../aggregation'
require 'unicode_plot'

# If the line color is specified as a number, the program will display an error
# message to the user and exit. Remove this patch when UnicodePlot is improved.

module UnicodePlot
  class << self
    alias lineplot_original lineplot
    def lineplot(*args, **kw)
      if kw[:color].is_a? Numeric
        warn <<~EOS
          YouPlot: Line colors cannot be specified by numerical values.

          For more information, please see the following issue.
          https://github.com/red-data-tools/unicode_plot.rb/issues/34
        EOS
        YouPlot.run_as_executable ? exit(1) : raise(Error)
      end
      lineplot_original(*args, **kw)
    end
  end
end

module YouPlot
  # plotting functions.
  module Backends
    module UnicodePlot
      class Error < StandardError; end

      # Raised when all values are missing.
      class NoDataError < ArgumentError; end

      module_function

      def display_text(value)
        return value unless value.is_a?(String)

        if value.encoding == Encoding::BINARY
          # Decode UTF-8 before checking for controls so multibyte characters stay intact.
          value = value.dup.force_encoding(Encoding::UTF_8).scrub('.')
        elsif value.encoding != Encoding::UTF_8
          value = value.encode(Encoding::UTF_8, undef: :replace)
        end

        value.gsub(/[[:cntrl:]]/, '.')
      end
      private_class_method :display_text

      def display_headers(data)
        data.headers&.map { |header| display_text(header) }
      end
      private_class_method :display_headers

      def barplot(data, params, fmt = nil, count: false, reverse: false)
        headers = display_headers(data)
        series = data.series
        # `uplot count`
        if count
          raise_if_no_data(series[0])
          series = YouPlot::Aggregation.count_values(series[0], reverse: reverse)
          params.title ||= headers[0] if headers
        end
        raise_if_no_data(series.find { |column| !column.empty? })
        if series.size == 1
          # If there is only one series.use the line number for label.
          params.title ||= headers[0] if headers
          labels = Array.new(series[0].size) { |i| (i + 1).to_s }
          raw_values = series[0]
          values = series[0].map(&:to_f)
        else
          # If there are 2 or more series...
          if fmt == 'yx'
            # assume that the first 2 series are the y and x series respectively.
            x_col = 1
            y_col = 0
          else
            # assume that the first 2 series are the x and y series respectively.
            x_col = 0
            y_col = 1
          end
          params.title ||= headers[y_col] if headers
          labels = series[x_col].map { |label| display_text(label) }
          raw_values = series[y_col]
          values = if count
                     series[y_col].map(&:to_i)
                   else
                     series[y_col].map(&:to_f)
                   end
        end
        values = values.map(&:to_i) if count || integer_display_values?(values, raw_values)
        ::UnicodePlot.barplot(labels, values, **params.to_hc)
      end

      # True only for integer literals: "3" => true, "3.0" => false.
      def integer_display_values?(values, raw_values)
        values.all? { |v| v.finite? && v == v.to_i } &&
          raw_values.all? { |v| integer_literal?(v) }
      end

      def integer_literal?(value)
        # Matches "3" and "-12", but not "3.0".
        value.to_s.match?(/\A[+-]?\d+\z/)
      end

      def histogram(data, params)
        headers = display_headers(data)
        series = data.series
        params.title ||= headers[0] if headers
        raise_if_no_data(series[0])
        values = present_values(series[0])
        raise_if_no_data(values)
        ::UnicodePlot.histogram(values, **params.to_hc)
      end

      # An empty cell is a missing value, not a zero.
      def missing?(value)
        value.to_s.strip.empty?
      end

      def present_values(series)
        series.reject { |v| missing?(v) }.map(&:to_f)
      end

      # Keep the points that have both an x and a y value.
      def present_points(xs, ys, for_line: false)
        points = xs.zip(ys).reject { |point| point.any? { |v| missing?(v) } }
        return if points.empty?

        # The line renderer treats a single pair as the intercept and slope.
        points *= 2 if for_line && points.size == 1
        points.map { |point| point.map(&:to_f) }.transpose
      end

      def raise_if_no_data(data)
        raise NoDataError, 'There are no values to plot.' if data.nil? || data.empty?
      end

      def line(data, params, fmt = nil)
        headers = display_headers(data)
        series = data.series
        raise_if_no_data(series)
        if series.size == 1
          # If there is only one series, it is assumed to be sequential data.
          params.ylabel ||= headers[0] if headers
          points = present_points((1..series[0].size).to_a, series[0], for_line: true)
          raise_if_no_data(points)
          ::UnicodePlot.lineplot(*points, **params.to_hc)
        else
          # If there are 2 or more series...
          if fmt == 'yx'
            # assume that the first 2 series are the y and x series respectively.
            x_col = 1
            y_col = 0
          else
            # assume that the first 2 series are the x and y series respectively.
            x_col = 0
            y_col = 1
          end
          if headers
            params.xlabel ||= headers[x_col]
            params.ylabel ||= headers[y_col]
          end
          points = present_points(series[x_col], series[y_col], for_line: true)
          raise_if_no_data(points)
          ::UnicodePlot.lineplot(*points, **params.to_hc)
        end
      end

      def get_method2(method1)
        "#{method1}!".to_sym
      end

      def plot_xyy(data, method1, params)
        x, *ys = data.series
        headers = display_headers(data)
        params.xlabel ||= headers[0] if headers
        plot_pairs(ys.map { |y| [x, y] }, headers&.drop(1), method1, params)
      end

      def plot_xyxy(data, method1, params)
        names = display_headers(data)&.each_slice(2)&.map(&:first)
        plot_pairs(data.series.each_slice(2), names, method1, params)
      end

      def plot_pairs(pairs, names, method1, params)
        for_line = method1 == :lineplot
        # Leave out a series without any points.
        series = pairs.each_with_index.map do |(x, y), i|
          points = present_points(x, y, for_line: for_line)
          [*points, names&.[](i)] if points
        end.compact
        raise_if_no_data(series)

        # Fit the axes to all series, not only to the first one.
        xlim = series.flat_map { |x, _, _| x }.minmax
        ylim = series.flat_map { |_, y, _| y }.minmax
        x1, y1, name1 = series.shift
        plot = ::UnicodePlot.public_send(method1, x1, y1, **{ name: name1, xlim: xlim, ylim: ylim }.merge(params.to_hc))
        method2 = get_method2(method1)
        series.each do |xi, yi, name|
          ::UnicodePlot.public_send(method2, plot, xi, yi, name: name)
        end
        plot
      end

      def plot_fmt(data, fmt, method1, params)
        case fmt
        when 'xyy'
          plot_xyy(data, method1, params)
        when 'xyxy'
          plot_xyxy(data, method1, params)
        when 'yx'
          raise "Incorrect format: #{fmt}"
        else
          raise "Unknown format: #{fmt}"
        end
      end

      def lines(data, params, fmt = 'xyy')
        check_series_size(data, fmt)
        plot_fmt(data, fmt, :lineplot, params)
      end

      def scatter(data, params, fmt = 'xyy')
        check_series_size(data, fmt)
        plot_fmt(data, fmt, :scatterplot, params)
      end

      def density(data, params, fmt = 'xyy')
        check_series_size(data, fmt)
        plot_fmt(data, fmt, :densityplot, params)
      end

      def boxplot(data, params)
        headers = display_headers(data)
        series = data.series
        headers ||= (1..series.size).map(&:to_s)
        series = series.map { |s| present_values(s) }
        # No box for a column without any values.
        boxes = headers.zip(series).reject { |_, s| s.empty? }
        raise_if_no_data(boxes)

        headers, series = boxes.transpose
        ::UnicodePlot.boxplot(headers, series, **params.to_hc)
      end

      def colors(color_names = false)
        # FIXME
        s = String.new
        ::UnicodePlot::StyledPrinter::TEXT_COLORS.each do |k, v|
          s << v
          s << k.to_s
          unless color_names
            s << "\t"
            s << '  ●'
          end
          s << "\033[0m"
          s << "\t"
        end
        s << "\n"
        def s.render(obj)
          obj.print(self)
        end
        s
      end

      def check_series_size(data, fmt)
        series = data.series
        raise_if_single_series(data, series) if series.size == 1
        raise_if_odd_series_for_xyxy(data, fmt, series)
      end

      def raise_if_single_series(data, series)
        warn <<~EOS
          YouPlot: There is only one series of input data. Please check the delimiter.

          Headers: \e[35m#{data.headers.inspect}\e[0m
          The first item is: \e[35m\"#{display_text(series[0][0])}\"\e[0m
          The last item is : \e[35m\"#{display_text(series[0][-1])}\"\e[0m
        EOS
        raise_plot_error
      end

      def raise_if_odd_series_for_xyxy(data, fmt, series)
        return unless fmt == 'xyxy'
        return if series.size.even?

        warn <<~EOS
          YouPlot: In the xyxy format, the number of series must be even.

          Number of series: \e[35m#{series.size}\e[0m
          Headers: \e[35m#{data.headers.inspect}\e[0m
        EOS
        raise_plot_error
      end

      def raise_plot_error
        # NOTE: Error messages cannot be colored.
        YouPlot.run_as_executable ? exit(1) : raise(Error)
      end
    end
  end
end
