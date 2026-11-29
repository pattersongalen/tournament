require "test_helper"

class Catches::HeatMapMemberFiltersTest < ActiveSupport::TestCase
  setup do
    @walleye = create(:species, name: "Walleye")
    @tagged = create(:species, name: Species::TAGGED_WALLEYE_NAME)
    @pike = create(:species, name: "Pike")
    @perch = create(:species, name: "Perch")
    @species = [@walleye, @tagged, @pike, @perch]
    @released = [[2026, :spring], [2026, :summer], [2027, :spring]]
  end

  def filters(params, released = @released)
    Catches::HeatMapMemberFilters.from_params(ActionController::Parameters.new(params), released: released,
                                                                                      species: @species)
  end

  test "a first visit is Walleye with tagged walleye, every released season and every band" do
    f = filters({})

    assert_equal "walleye", f.group
    assert_equal [@walleye.id, @tagged.id].sort, f.to_query[:species_ids].sort
    assert_equal [2026, 2027], f.years
    assert_equal %i[spring summer], f.seasons
    assert_equal [Date.new(2026, 5, 1)..Date.new(2026, 6, 30), Date.new(2026, 7, 1)..Date.new(2026, 8, 31),
                  Date.new(2027, 5, 1)..Date.new(2027, 6, 30)], f.to_query[:periods]
    assert_nil f.to_query[:length_bands]
  end

  test "members always get participants only, whatever they ask for" do
    [{}, { group: "pike" }, { participants_only: "false", filtered: "1" }, { all_members: "1" }].each do |params|
      assert_equal true, filters(params).to_query[:participants_only], params.inspect
    end
  end

  test "Pike is Pike alone, and ignores length bands" do
    f = filters(group: "pike", filtered: "1", lengths: ["", "over_61"])

    assert_equal [@pike.id], f.to_query[:species_ids]
    assert_nil f.to_query[:length_bands]
  end

  test "any other species group falls back to Walleye" do
    ["perch", "Pike", "", "walleye,pike", ["pike"], { a: "pike" }, nil].each do |value|
      assert_equal "walleye", filters(group: value).group, value.inspect
    end
  end

  test "only released year and season pairs ever become periods" do
    # 2027 summer is not released, though both its year and its season are.
    f = filters(filtered: "1", years: ["", "2027"], seasons: ["", "summer"])
    assert_equal [], f.to_query[:periods]

    f = filters(filtered: "1", years: ["", "2027", "2028", "1999"], seasons: ["", "spring", "ice", "banana"])
    assert_equal [Date.new(2027, 5, 1)..Date.new(2027, 6, 30)], f.to_query[:periods]
  end

  test "nothing released means no periods at all" do
    f = filters({}, [])

    assert f.nothing_released?
    assert_equal [], f.to_query[:periods]
    assert_equal [], f.available_years
    assert_equal [], f.available_seasons
  end

  test "ticked bands narrow Walleye; a list left out means every band" do
    assert_equal %w[45_55 55_61], filters(filtered: "1", lengths: ["", "45_55", "55_61", "banana"]).to_query[:length_bands]
    assert_equal [], filters(filtered: "1", lengths: [""]).to_query[:length_bands]
    assert_nil filters(filtered: "1", group: "walleye").to_query[:length_bands]
  end

  test "unticking every year or season shows none" do
    assert_equal [], filters(filtered: "1", years: [""]).to_query[:periods]
    assert_equal [], filters(filtered: "1", seasons: [""]).to_query[:periods]
  end

  test "a missing Walleye or Pike species row does not raise" do
    f = Catches::HeatMapMemberFilters.from_params(ActionController::Parameters.new(group: "pike"),
                                                  released: @released, species: [@walleye])
    assert_equal [], f.to_query[:species_ids]
  end
end
