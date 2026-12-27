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

  test :missing_files_are_skipped do
    missing = File.join(@dir, 'missing.tsv')
    message = "No such file or directory @ rb_sysopen - #{missing}\n"
    a = uplot('bar', '-H', @a)

    assert_equal a + message, uplot('bar', '-H', @a, missing)
    assert_equal message + a, uplot('bar', '-H', missing, @a)
    assert_match message, uplot('bar', '-H', missing, success: false)
  end

  test :output_files_keep_every_input do
    plots = write('plots.txt', 'old')
    data  = write('data.tsv', 'old')
    uplot('bar', '-H', '-o', plots, '-O', data, @a, @b)

    assert_equal uplot('bar', '-H', @a, @b), File.read(plots, encoding: 'UTF-8')
    assert_equal File.read(@a) + File.read(@b), File.read(data)
  end

  test :progressive_mode_passes_every_row_to_a_file do
    data = write('data.tsv', 'old')
    uplot('line', '-H', '--progress', '-O', data, @a)

    assert_equal File.read(@a), File.read(data)
  end

  test :progressive_mode_updates_the_labels do
    # The second row adds a series, so that its name belongs on the y-axis.
    assert_match(/temperature/, uplot('line', '-H', '-T', '--progress', stdin: "day\t1\t2\ntemperature\t20\t25\n"))
  end
end
