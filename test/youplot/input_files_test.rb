# frozen_string_literal: true

require 'open3'
require 'rbconfig'
require 'tmpdir'
require_relative '../test_helper'

# ARGF can't be reset within a process, so the files are given to the real command.
class YouPlotInputFilesTest < Test::Unit::TestCase
  LIB   = File.expand_path('../../lib', __dir__)
  UPLOT = File.expand_path('../../exe/uplot', __dir__)

  def setup
    @dir = Dir.mktmpdir
    @a   = write('a.tsv', "x\tcats\n1\t2\n2\t3\n")
    @b   = write('b.tsv', "y\tdogs\n5\t70\n6\t80\n")
  end

  def teardown
    FileUtils.remove_entry(@dir)
  end

  def write(name, text)
    File.join(@dir, name).tap { |path| File.write(path, text) }
  end

  def uplot(*args, stdin: '', success: true)
    _, err, status = Open3.capture3(RbConfig.ruby, '-I', LIB, UPLOT, *args, stdin_data: stdin)
    assert_equal success, status.success?
    err.force_encoding('UTF-8')
  end

  %w[bar line].each do |command|
    test "#{command} draws every file with its own labels" do
      assert_equal uplot(command, '-H', @a) + uplot(command, '-H', @b),
                   uplot(command, '-H', @a, @b)
    end
  end

  test :stdin_is_read_in_argument_order do
    expected = uplot('bar', '-H', @a) + uplot('bar', '-H', @b)
    assert_equal expected, uplot('bar', '-H', '-', @b, stdin: File.read(@a))
  end

  test :missing_files_are_skipped do
    missing = File.join(@dir, 'missing.tsv')
    message = "No such file or directory @ rb_sysopen - #{missing}\n"
    a = uplot('bar', '-H', @a)

    assert_equal a + message, uplot('bar', '-H', @a, missing)
    assert_equal message + a, uplot('bar', '-H', missing, @a)
    assert_equal a + message + uplot('bar', '-H', @b), uplot('bar', '-H', @a, missing, @b)
    assert_match message, uplot('bar', '-H', missing, success: false)
  end

  test :empty_files_are_skipped_when_there_is_data do
    empty = write('empty.tsv', '')
    expected = uplot('bar', '-H', @a) + uplot('bar', '-H', @b)
    assert_equal expected, uplot('bar', '-H', '--encoding', 'UTF-8', empty, @a, empty, @b, empty)
  end

  test :empty_input_is_an_error do
    empty = write('empty.tsv', '')
    assert_equal "YouPlot: No input data.\n", uplot('bar', empty, success: false)
    assert_equal "YouPlot: No input data.\n", uplot('bar', success: false)
  end

  test :output_files_keep_every_input do
    plots = write('plots.txt', 'old')
    data  = write('data.tsv', 'old')
    uplot('bar', '-H', '-o', plots, '-O', data, @a, @b)

    assert_equal uplot('bar', '-H', @a, @b), File.read(plots, encoding: 'UTF-8')
    assert_equal File.read(@a) + File.read(@b), File.read(data)
  end

  test :two_paths_to_the_same_file_share_one_output_stream do
    out = File.join(@dir, 'both.txt')
    uplot('bar', '-H', '-O', out, '-o', File.join(@dir, '.', 'both.txt'), @a, @b)

    expected = [@a, @b].map { |path| File.read(path) + uplot('bar', '-H', path) }.join
    assert_equal expected, File.read(out, encoding: 'UTF-8')
  end

  test :progressive_mode_passes_every_row_to_a_file do
    data = write('data.tsv', 'old')
    uplot('line', '-H', '--progress', '-O', data, @a)

    assert_equal File.read(@a), File.read(data)
  end

  test :progressive_mode_rejects_plot_files_before_opening_them do
    plots = write('plots.txt', 'old')
    error = uplot('line', '--progress', '-o', plots, @a, success: false)

    assert_include error, 'In progressive mode, output to a file is not possible.'
    assert_equal 'old', File.read(plots)
  end
end
