# frozen_string_literal: true

require 'tempfile'
require 'stringio'

require_relative 'dsv'
require_relative 'parser'

require_relative 'backends/unicode_plot'

module YouPlot
  Data = Struct.new(:headers, :series)

  class Command
    attr_accessor :command, :params, :options
    attr_reader :data, :parser

    def initialize(argv = ARGV)
      @argv    = argv
      @parser  = Parser.new
      @command = nil
      @params  = nil
      @options = nil
      @backend = YouPlot::Backends::UnicodePlot
    end

    def run_as_executable
      YouPlot.run_as_executable = true
      run
    end

    def run
      @output_streams = {}
      parser.parse_options(@argv)
      @command ||= parser.command
      @options ||= parser.options
      @params  ||= parser.params

      # color command
      if %i[colors color colours colour].include? @command
        plot = create_plot
        output_plot(plot)
        return
      end

      if options[:progressive]
        run_progressive
      else
        run_normal
      end
    ensure
      finish_outputs
    end

    private

    def run_normal
      plotted = false
      while (input = read_input)
        main(input)
        plotted = true
        # Reading stdin again would require a second Ctrl-D on a terminal.
        break if ARGV.empty?
      end
      return if plotted

      message = 'YouPlot: No input data.'
      abort message if YouPlot.run_as_executable?
      raise ArgumentError, message
    end

    def read_input
      Kernel.gets(nil)
    rescue Errno::ENOENT => e
      warn e.message
      retry
    end

    def run_progressive
      out = progressive_output
      stop = false
      last_rendered_lines = 0
      Signal.trap(:INT) { stop = true }

      # make cursor invisible
      out.print "\e[?25l"

      # mainloop
      begin
        while (input = Kernel.gets)
          n = main_progressive(input)
          # Track the latest plot height so cleanup can move below the plot.
          last_rendered_lines = n if n && n > 0
          break if stop

          out.print "\e[#{n}F" if n && n > 0
        end
      ensure
        sanitize_progressive_output(out, last_rendered_lines)
      end
    end

    def progressive_output
      out = options[:output]
      raise 'In progressive mode, output to a file is not possible.' if out.is_a?(String)
      return out if out.respond_to?(:print) && out.respond_to?(:flush)

      raise 'In progressive mode, output to a file is not possible.'
    end

    def sanitize_progressive_output(out = progressive_output, last_rendered_lines = 0)
      # Move below the last rendered plot (CSI n E).
      out.print "\e[#{last_rendered_lines}E" if last_rendered_lines > 0
      # Clear from cursor to end of screen (CSI 0 J).
      out.print "\e[0J"
      # Show cursor again (CSI ?25 h).
      out.print "\e[?25h"
    end

    def main(input)
      # Outputs input data to a file or stdout.
      output_data(input)

      @data = parse_dsv(input)

      # Debug mode, show parsed results
      pp @data if options[:debug]

      # When run as a program instead of a library
      if YouPlot.run_as_executable?
        begin
          plot = create_plot
        rescue ArgumentError => e
          # Show only one line of error.
          warn e.backtrace[0]
          # Show error message in purple
          warn "\e[35m#{e}\e[0m"
          # Explicitly terminated with exit code: 1
          exit 1
        end

      # When running YouPlot as a library (e.g. for testing)
      else
        plot = create_plot
      end

      output_plot(plot)
    end

    def main_progressive(input)
      output_data(input)

      row = parse_progressive_row(input)
      return 0 if row.nil?

      @data = progressive_update_data(row)
      return 0 if @data.nil?

      begin
        plot = create_plot
      rescue Backends::UnicodePlot::NoDataError
        # Wait for the first row that has a value.
        return 0
      end
      output_plot_progressive(plot)
    end

    def parse_progressive_row(input)
      line = normalize_input_encoding!(input)

      begin
        row = CSV.parse_line(line, col_sep: options[:delimiter])
      rescue CSV::MalformedCSVError => e
        warn 'Failed to parse the text. '
        warn 'Please try to set the correct character encoding with --encoding option.'
        warn e.backtrace.grep(/youplot/).first
        exit 1
      rescue ArgumentError => e
        warn 'Failed to parse the text. '
        warn e.backtrace.grep(/youplot/).first
        exit 1
      end

      return nil if row.nil? || row.empty? || row.all?(&:nil?)

      row
    end

    def progressive_update_data(row)
      init_progressive_state

      return nil if consume_progressive_header?(row)

      append_progressive_row(row)
      progressive_data
    end

    def init_progressive_state
      return if @progressive_initialized

      @progressive_initialized = true
      @progressive_headers = options[:headers] ? [] : nil
      @progressive_series = []
      @progressive_header_consumed = false
      @progressive_row_count = 0
    end

    def consume_progressive_header?(row)
      return false unless options[:headers]
      return false if options[:transpose]
      return false if @progressive_header_consumed

      @progressive_headers = row
      @progressive_header_consumed = true
      true
    end

    def append_progressive_row(row)
      if options[:headers] && options[:transpose]
        @progressive_headers << row[0]
        @progressive_series << row[1..-1]
      elsif options[:transpose]
        @progressive_series << row
      else
        append_progressive_columns(row)
      end
    end

    def progressive_data
      DSV.build_data(@progressive_headers, @progressive_series)
    end

    def append_progressive_columns(row)
      if row.size > @progressive_series.size
        (@progressive_series.size...row.size).each do |i|
          @progressive_series[i] = Array.new(@progressive_row_count, nil)
        end
      end

      0.upto(@progressive_series.size - 1) do |i|
        @progressive_series[i] << row[i]
      end

      @progressive_row_count += 1
    end

    def parse_dsv(input)
      # If encoding is specified, convert to UTF-8
      normalize_input_encoding!(input)

      begin
        data = DSV.parse(input, options[:delimiter], options[:headers], options[:transpose])
      rescue CSV::MalformedCSVError => e
        warn 'Failed to parse the text. '
        warn 'Please try to set the correct character encoding with --encoding option.'
        warn e.backtrace.grep(/youplot/).first
        exit 1
      rescue ArgumentError => e
        warn 'Failed to parse the text. '
        warn e.backtrace.grep(/youplot/).first
        exit 1
      end

      data
    end

    def normalize_input_encoding!(input)
      return input unless options[:encoding]

      input.force_encoding(options[:encoding])
           .encode!('utf-8')
    end

    def create_plot
      params = self.params.dup

      case command
      when :bar, :barplot
        @backend.barplot(data, params, options[:fmt])
      when :count, :c
        @backend.barplot(data, params, count: true, reverse: options[:reverse])
      when :hist, :histogram
        @backend.histogram(data, params)
      when :line, :lineplot, :l
        @backend.line(data, params, options[:fmt])
      when :lines, :lineplots, :ls
        @backend.lines(data, params, options[:fmt])
      when :scatter, :s
        @backend.scatter(data, params, options[:fmt])
      when :density, :d
        @backend.density(data, params, options[:fmt])
      when :box, :boxplot
        @backend.boxplot(data, params)
      when :colors, :color, :colours, :colour
        @backend.colors(options[:color_names])
      else
        raise "unrecognized plot_type: #{command}"
      end
    end

    # Open on first write so a failed or empty input cannot truncate an unused file.
    def output_stream(destination)
      case destination
      when String
        @output_streams[destination] ||= open_output_file(destination)
      when Tempfile
        @output_streams[destination] ||= destination.tap do |file|
          file.truncate(0)
          file.rewind
        end
      else
        destination
      end
    end

    def open_output_file(path)
      # -o and -O may name the same file through different paths.
      @output_streams.each_value do |stream|
        return stream if File.identical?(stream, path)
      end
      File.open(path, 'w')
    end

    def finish_outputs
      error = nil
      @output_streams.values.uniq.each do |stream|
        # Callers own their Tempfiles and expect to read them after run.
        stream.is_a?(Tempfile) ? stream.rewind : stream.close
      rescue IOError, SystemCallError => e
        # Finish the other output even if flushing this one failed.
        error ||= e
      end
      raise error if error
    end

    def output_data(input)
      out = output_stream(options[:pass])
      return unless out.respond_to?(:print)

      out.print(input)
      out.flush if options[:progressive] && out.respond_to?(:flush)
    end

    def output_plot(plot)
      out = output_stream(options[:output])
      plot.render(out) if out.respond_to?(:write)
    end

    def output_plot_progressive(plot)
      target = progressive_output

      # RefactorMe
      out = StringIO.new(String.new)
      def out.tty?
        true
      end
      plot.render(out)
      lines = out.string.lines
      lines.each do |line|
        target.print line.chomp
        target.print "\e[0K"
        target.puts
      end
      target.print "\e[0J"
      target.flush
      lines.size
    end
  end
end
