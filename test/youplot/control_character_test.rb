# frozen_string_literal: true

require 'stringio'
require_relative '../test_helper'

class YouPlotControlCharacterTest < Test::Unit::TestCase
  def setup
    @stdin  = $stdin
    @stdout = $stdout
    @stderr = $stderr
    $stdout = StringIO.new
    $stderr = StringIO.new
  end

  def teardown
    $stdin  = @stdin
    $stdout = @stdout
    $stderr = @stderr
  end

  test :bar_replaces_controls_with_dots_in_the_title_and_labels do
    input = "category,total\u0007\nCafé\u001B\u009B,1\n"
    $stdin = StringIO.new(input)

    YouPlot::Command.new(%w[bar -H -d, --pass]).run

    plot = $stderr.string
    assert_include plot, 'total.'
    assert_include plot, 'Café..'
    assert_not_match(/[\u0007\u001B\u009B]/, plot)
    assert_equal input, $stdout.string
  end

  test :bar_preserves_utf8_characters_in_binary_input do
    input = "name,Price €\n🌍\u009B,1\n€\x85,2\n".b
    $stdin = StringIO.new(input)

    command = YouPlot::Command.new(%w[bar -H -d, --pass])
    command.run

    plot = $stderr.string
    assert_include plot, 'Price €'
    assert_include plot, '🌍.'
    assert_include plot, '€.'
    assert_equal input, $stdout.string.b
    assert_equal "🌍\u009B".b, command.data.series[0][0]
  end

  test :count_replaces_controls_after_aggregation do
    $stdin = StringIO.new("A\u0007\nA\u0007\nA.\n")

    YouPlot::Command.new(['count']).run

    # A literal dot and a control character still belong to different categories.
    assert_equal 2, $stderr.string.scan('A.').length
  end

  test :lineplots_replace_controls_in_the_axis_and_series_names do
    $stdin = StringIO.new("Year\u0007,Café\u007F,Tea\u009B\n1,2,3\n2,3,4\n")

    YouPlot::Command.new(%w[lines -H -d,]).run

    plot = $stderr.string
    assert_include plot, 'Year.'
    assert_include plot, 'Café.'
    assert_include plot, 'Tea.'
    assert_not_match(/[\u0007\u007F\u009B]/, plot)
  end

  test :series_warning_replaces_controls_and_preserves_its_own_color do
    $stdin = StringIO.new("first\u0007\nlast\u007F\n")

    assert_raise(YouPlot::Backends::UnicodePlot::Error) do
      YouPlot::Command.new(['lines']).run
    end

    warning = $stderr.string
    assert_include warning, "\e[35m\"first.\"\e[0m"
    assert_include warning, "\e[35m\"last.\"\e[0m"
    assert_not_match(/[\u0007\u007F]/, warning)
  end
end
