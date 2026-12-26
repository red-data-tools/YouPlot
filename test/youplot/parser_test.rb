# frozen_string_literal: true

require 'tempfile'
require 'tmpdir'
require 'stringio'
require 'yaml'
require_relative '../test_helper'

class YouPlotParserTest < Test::Unit::TestCase
  def setup
    # find_config_file sets MYYOUPLOTRC as a side effect; isolate tests.
    @original_myyouplotrc = ENV['MYYOUPLOTRC']
    ENV.delete('MYYOUPLOTRC')
  end

  def teardown
    # Restore to avoid leaking into other tests.
    if @original_myyouplotrc.nil?
      ENV.delete('MYYOUPLOTRC')
    else
      ENV['MYYOUPLOTRC'] = @original_myyouplotrc
    end
  end

  def with_temp_config(content)
    Tempfile.create(['youplot', '.yml']) do |file|
      file.write(content)
      file.flush
      yield file.path
    end
  end

  def capture_stdout
    original_stdout = $stdout
    stdout = StringIO.new
    $stdout = stdout
    yield
    stdout.string
  ensure
    $stdout = original_stdout
  end

  def with_stdout(stdout)
    original_stdout = $stdout
    $stdout = stdout
    yield
  ensure
    $stdout = original_stdout
  end

  test :cli_overrides_config_file_values do
    with_temp_config(<<~YAML) do |config_path|
      width: 80
      labels: true
      delimiter: ","
      fmt: yx
    YAML
      parser = YouPlot::Parser.new
      parser.parse_options(['line', '--config', config_path, '--no-labels', '-w', '40', '--fmt', 'xy'])

      assert_equal 40, parser.params.width
      assert_equal false, parser.params.labels
      assert_equal ',', parser.options.delimiter
      assert_equal 'xy', parser.options.fmt
    end
  end

  test :names_from_config_file_and_closed_option_become_symbols do
    with_temp_config("border: corners\ncanvas: dot\ncolor: red\nxscale: log10\n") do |config_path|
      parser = YouPlot::Parser.new
      parser.parse_options(['hist', '--config', config_path, '--closed', 'right'])

      assert_equal :corners, parser.params.border
      assert_equal :dot, parser.params.canvas
      assert_equal :red, parser.params.color
      assert_equal :log10, parser.params.xscale
      assert_equal :right, parser.params.closed
    end
  end

  test :config_file_accepts_utf8_bom do
    with_temp_config("\uFEFFtitle: Café\n") do |config_path|
      parser = YouPlot::Parser.new
      parser.parse_options(['line', '--config', config_path])

      assert_equal 'Café', parser.params.title
    end
  end

  test :config_file_rejects_ruby_symbols do
    with_temp_config("color: :red\n") do |config_path|
      ENV['MYYOUPLOTRC'] = config_path

      assert_raise(Psych::DisallowedClass) { YouPlot::Parser.new.show_config_info }
    end
  end

  test :config_file_rejects_yaml_aliases do
    with_temp_config("title: &label Example\nxlabel: *label\n") do |config_path|
      ENV['MYYOUPLOTRC'] = config_path

      assert_raise_kind_of(Psych::BadAlias) { YouPlot::Parser.new.show_config_info }
    end
  end

  test :config_file_syntax_error_identifies_the_file do
    with_temp_config("title: [\n") do |config_path|
      ENV['MYYOUPLOTRC'] = config_path

      error = assert_raise(Psych::SyntaxError) { YouPlot::Parser.new.show_config_info }
      assert_equal config_path, error.file
    end
  end

  test :configured_height_only_applies_to_plots_with_adjustable_height do
    with_temp_config("height: 12\nwidth: 60\n") do |path|
      %w[bar barplot count c hist histogram box boxplot].each do |command|
        parser = YouPlot::Parser.new
        parser.parse_options([command, '--config', path])
        assert_nil parser.params.height, command
        assert_equal 60, parser.params.width, command
      end

      parser = YouPlot::Parser.new
      parser.parse_options(['line', '--config', path])
      assert_equal 12, parser.params.height
    end
  end

  test :explicit_height_for_data_sized_plots do
    [%w[count -h 80], %w[--height 10 bar]].each do |args|
      error = assert_raise(YouPlot::Parser::Error) { YouPlot::Parser.new.parse_options(args) }
      assert_match(/--height/, error.message)
    end
  end

  test :bar_help_explains_that_the_data_determines_height do
    help = capture_stdout { YouPlot::Parser.new.parse_options(%w[bar --help]) }
    assert_match(/height.*determined by the data/, help)
  end

  test :explicit_config_file_overrides_default_search do
    Dir.mktmpdir do |dir|
      Dir.chdir(dir) do
        # Create a config file in the current directory
        File.write('.youplot.yml', "width: 10\n")

        # Explicitly specify a different config file
        with_temp_config("width: 80\n") do |config_path|
          parser = YouPlot::Parser.new
          parser.parse_options(['line', "--config=#{config_path}"])

          assert_equal 80, parser.params.width
        end
      end
    end
  end

  test :show_config_info_uses_explicit_config_file do
    with_temp_config("width: 80\n") do |config_path|
      parser = YouPlot::Parser.new
      parser.parse_options(['line', "--config=#{config_path}"])

      output = capture_stdout do
        parser.show_config_info
      end

      assert_include output, "config file : #{config_path}"
      # Hash#inspect format differs by Ruby version:
      # `"key" => val` (< 3.0) vs `"key"=>val` (>= 3.0)
      assert_match(/"width"\s*=>\s*80/, output)
    end
  end

  test :show_config_info_finds_default_config_file do
    Dir.mktmpdir do |dir|
      Dir.chdir(dir) do
        File.write('.youplot.yml', "width: 42\n")

        parser = YouPlot::Parser.new
        output = capture_stdout do
          parser.show_config_info
        end

        assert_include output, 'config file : '
        assert_include output, '.youplot.yml'
        assert_match(/"width"\s*=>\s*42/, output)
      end
    end
  end

  test :config_hyphen_output_uses_stdout do
    stdout = StringIO.new

    with_stdout(stdout) do
      with_temp_config(%("output": "-"\n"pass": "-"\n)) do |config_path|
        parser = YouPlot::Parser.new
        parser.parse_options(['line', "--config=#{config_path}"])

        assert_same stdout, parser.options.output
        assert_same stdout, parser.options.pass
      end
    end
  end
end
