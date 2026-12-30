# frozen_string_literal: true

require 'stringio'
require_relative '../test_helper'

# An empty cell is a missing value. It must not be plotted as 0.
class YouPlotMissingValueTest < Test::Unit::TestCase
  def setup
    @stdin  = $stdin
    @stderr = $stderr
  end

  def teardown
    $stdin  = @stdin
    $stderr = @stderr
  end

  def plot(command, *rows, header: 'x,a,b', options: [])
    $stdin  = StringIO.new([header, *rows].join("\n"))
    $stderr = StringIO.new
    YouPlot::Command.new([command, '-H', '-d,', *options]).run
    $stderr.string
  end

  test :histogram do
    assert_equal plot('hist', '22,1', '38,1', '26,1', '35,1', header: 'age,sex'),
                 plot('hist', '22,1', ',1', '38,1', '26,1', ' ,1', '35,1', header: 'age,sex')
  end

  test :boxplot_with_columns_of_different_length do
    actual = plot('box', '10,11', '12,13', '14,', '16,', header: 'a,b')
    assert_match(/^ +10 +13 +16 *$/, actual)
  end

  test :boxplot_with_an_empty_column do
    assert_equal plot('box', '10', '12', '14', header: 'a'),
                 plot('box', '10,', '12,', '14,', header: 'a,b')
  end

  test :line do
    assert_equal plot('line', '1,20', '2,22', '4,21', header: 'x,a'),
                 plot('line', '1,20', '2,22', '3,', '4,21', ',30', header: 'x,a')
  end

  %w[lines scatter density].each do |command|
    test command do
      assert_equal plot(command, '1,20', '2,22', '4,21', header: 'x,a'),
                   plot(command, '1,20', '2,22', '3,', '4,21', header: 'x,a')
    end

    test "#{command} without values in the first series" do
      assert_equal plot(command, '1,20', '2,22', '4,21', header: 'x,b'),
                   plot(command, '1,,20', '2,,22', '3,,', '4,,21')
    end
  end

  test :lines_with_a_single_value do
    assert_equal plot('lines', '1,20,', '2,22,25', '2,22,25', '3,21,'),
                 plot('lines', '1,20,', '2,22,25', '3,21,')
  end

  %w[line lines].each do |command|
    test "#{command} with a single row" do
      assert_equal plot(command, '3,5', '3,5', header: 'x,a'),
                   plot(command, '3,5', header: 'x,a')
    end
  end

  test :density_with_a_single_value_in_one_series do
    actual = plot('density', '1,10,', '2,20,38', '3,30,')
    # Each of the four observations lands in its own cell at equal density.
    assert_equal 4, actual.count('█')
  end

  test :bar_with_an_empty_first_transposed_series do
    assert_raise_message('The given vectors must be of the same length') do
      plot('bar', 'y,2,3', header: 'x', options: ['-T'])
    end
  end

  %w[bar count].each do |command|
    test "#{command} with only a header" do
      assert_raise(YouPlot::Backends::UnicodePlot::NoDataError) do
        plot(command, header: 'x,a')
      end
    end
  end

  %w[hist box line lines].each do |command|
    test "#{command} without any values" do
      assert_raise(YouPlot::Backends::UnicodePlot::NoDataError) do
        plot(command, ' , ', ' , ', header: 'x,a')
      end
    end
  end

  %w[bar count hist box line lines scatter density].each do |command|
    test "#{command} with only blank lines" do
      [[], ['-T'], ['-H'], ['-H', '-T']].each do |options|
        $stdin  = StringIO.new("\n\n")
        $stderr = StringIO.new
        assert_raise(YouPlot::Backends::UnicodePlot::NoDataError, "#{command} #{options.join(' ')}") do
          YouPlot::Command.new([command, *options]).run
        end
      end
    end
  end
end
