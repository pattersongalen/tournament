require "test_helper"

class Catches::HeatMapSeasonsTest < ActiveSupport::TestCase
  test "each season covers its dates, and ice runs across New Year into the next year" do
    assert_equal Date.new(2026, 5, 1)..Date.new(2026, 6, 30), Catches::HeatMapSeasons.period(2026, :spring)
    assert_equal Date.new(2026, 7, 1)..Date.new(2026, 8, 31), Catches::HeatMapSeasons.period(2026, :summer)
    assert_equal Date.new(2026, 9, 1)..Date.new(2026, 11, 30), Catches::HeatMapSeasons.period(2026, :fall)
    assert_equal Date.new(2026, 12, 1)..Date.new(2027, 3, 31), Catches::HeatMapSeasons.period(2026, :ice)
  end

  test "the seasons leave out April and never overlap" do
    periods = Catches::HeatMapSeasons::SEASONS.map { |season| Catches::HeatMapSeasons.period(2026, season) }
    april = Date.new(2026, 4, 15)

    assert periods.none? { |period| period.cover?(april) }
    assert_equal 0, periods.combination(2).count { |a, b| a.cover?(b.begin) || b.cover?(a.begin) }
  end

  test "ice in January to March belongs to the year before" do
    assert Catches::HeatMapSeasons.period(2025, :ice).cover?(Date.new(2026, 2, 10))
    assert_not Catches::HeatMapSeasons.period(2026, :ice).cover?(Date.new(2026, 2, 10))
  end

  test "years offered run from the first catch, or this year, through next year" do
    club = create(:club)
    today = Date.new(2026, 11, 28)
    assert_equal [2026, 2027], Catches::HeatMapSeasons.years_for(club, today: today)

    angler = create(:user, club: club)
    create(:catch, user: angler, species: create(:species, name: "Walleye"), status: :synced,
                   latitude: 49.0, longitude: -95.0, length_inches: 20,
                   captured_at_device: Time.utc(2025, 6, 1, 12))
    assert_equal [2025, 2026, 2027], Catches::HeatMapSeasons.years_for(club, today: today)
    assert_equal [2027, 2028], Catches::HeatMapSeasons.years_for(create(:club), today: Date.new(2027, 1, 5))
  end

  test "a first catch in January to March is in the ice that began the year before, so that year is offered" do
    today = Date.new(2026, 11, 28)
    species = create(:species, name: "Walleye")
    { Time.utc(2026, 1, 20, 18) => [2025, 2026, 2027], Time.utc(2026, 3, 31, 18) => [2025, 2026, 2027],
      Time.utc(2026, 4, 1, 18) => [2026, 2027], Time.utc(2026, 12, 10, 18) => [2026, 2027] }.each do |caught_at, years|
      club = create(:club)
      create(:catch, user: create(:user, club: club), species: species, status: :synced, latitude: 49.0,
                     longitude: -95.0, length_inches: 20, captured_at_device: caught_at)

      assert_equal years, Catches::HeatMapSeasons.years_for(club, today: today), caught_at.to_s
    end
  end
end
