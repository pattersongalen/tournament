require "test_helper"

class HeatMapReleaseTest < ActiveSupport::TestCase
  setup { @club = create(:club) }

  test "a club releases each year and season once" do
    @club.heat_map_releases.create!(year: 2026, season: :spring)

    assert_not @club.heat_map_releases.build(year: 2026, season: :spring).valid?
    assert @club.heat_map_releases.build(year: 2026, season: :summer).valid?
    assert @club.heat_map_releases.build(year: 2027, season: :spring).valid?
    assert create(:club).heat_map_releases.build(year: 2026, season: :spring).valid?
  end

  test "the year must be a sensible whole number and the season one of the four" do
    assert_not @club.heat_map_releases.build(year: 1999, season: :spring).valid?
    assert_not @club.heat_map_releases.build(year: 2026.5, season: :spring).valid?
    assert_not @club.heat_map_releases.build(year: nil, season: :spring).valid?
    assert_raises(ArgumentError) { @club.heat_map_releases.build(year: 2026, season: :april) }
  end

  test "heat_map_released lists [year, season] pairs" do
    @club.heat_map_releases.create!(year: 2026, season: :ice)
    @club.heat_map_releases.create!(year: 2027, season: :spring)

    assert_equal [[2026, :ice], [2027, :spring]], @club.heat_map_released.sort
  end

  test "deleting a club removes its releases" do
    @club.heat_map_releases.create!(year: 2026, season: :ice)

    assert_difference -> { HeatMapRelease.count }, -1 do
      @club.destroy!
    end
  end
end
