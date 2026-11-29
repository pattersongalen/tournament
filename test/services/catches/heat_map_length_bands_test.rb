require "test_helper"

class Catches::HeatMapLengthBandsTest < ActiveSupport::TestCase
  test "the four bands in centimetres, as inch bounds rounded to the column's two decimals" do
    assert_equal [nil, 17.72], Catches::HeatMapLengthBands.inch_range("under_45")
    assert_equal [17.72, 21.65], Catches::HeatMapLengthBands.inch_range("45_55")
    assert_equal [21.65, 24.02], Catches::HeatMapLengthBands.inch_range("55_61")
    assert_equal [24.02, nil], Catches::HeatMapLengthBands.inch_range("over_61")
  end

  test "labels" do
    assert_equal ["Under 45 cm", "45 – 55 cm", "55 – 61 cm", "61 cm and over"],
                 Catches::HeatMapLengthBands::KEYS.map { |key| Catches::HeatMapLengthBands.label(key) }
  end
end
