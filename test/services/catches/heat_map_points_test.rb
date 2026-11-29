require "test_helper"

class Catches::HeatMapPointsTest < ActiveSupport::TestCase
  ZONE = "Saskatchewan"
  FROM = Date.new(2026, 9, 1)
  TO   = Date.new(2026, 9, 20)

  setup do
    @club = create(:club)
    @angler = create(:user, club: @club)
    @walleye = create(:species, name: "Walleye")
    @pike = create(:species, name: "Pike")
  end

  # The default catch of the spec's state table.
  def log_catch(**overrides)
    attrs = {
      user: @angler, species: @walleye, length_inches: 20, status: :synced,
      latitude: 49.76, longitude: -95.19,
      captured_at_device: Time.zone.local(2026, 9, 10, 12, 0)
    }.merge(overrides)
    create(:catch, **attrs)
  end

  def points(**overrides)
    query = { club: @club, species_ids: [@walleye.id, @pike.id], from: FROM, to: TO }.merge(overrides)
    Catches::HeatMapPoints.call(**query)
  end

  test "state table: which catches are included" do
    Time.use_zone(ZONE) do
      other_club_angler = create(:user, club: create(:club))
      gone = create(:user, club: @club, deactivated_at: Time.current)
      teammate = create(:user, club: @club)

      rows = {
        "1 the default catch"            => [true,  -> { log_catch }, {}],
        "2 status needs_review"          => [true,  -> { log_catch(status: :needs_review) }, {}],
        "3 status disqualified"          => [false, -> { log_catch(status: :disqualified) }, {}],
        "4 no latitude"                  => [false, -> { log_catch(latitude: nil) }, {}],
        "5 no longitude"                 => [false, -> { log_catch(longitude: nil) }, {}],
        "6 angler in another club"       => [false, -> { log_catch(user: other_club_angler) }, {}],
        "7 angler deactivated"           => [false, -> { log_catch(user: gone) }, {}],
        "8 species not chosen"           => [false, -> { log_catch(species: @pike) }, { species_ids: [@walleye.id] }],
        "9 min_length equal"             => [true,  -> { log_catch }, { min_length: 20.0 }],
        "10 min_length just above"       => [false, -> { log_catch }, { min_length: 20.25 }],
        "11 max_length equal"            => [true,  -> { log_catch }, { max_length: 20.0 }],
        "12 max_length just below"       => [false, -> { log_catch }, { max_length: 19.75 }],
        "13 on the from date, 00:05"     => [true,  -> { log_catch(captured_at_device: Time.zone.local(2026, 9, 1, 0, 5)) }, {}],
        "14 day before from, 23:55"      => [false, -> { log_catch(captured_at_device: Time.zone.local(2026, 8, 31, 23, 55)) }, {}],
        "15 on the to date, 23:55"       => [true,  -> { log_catch(captured_at_device: Time.zone.local(2026, 9, 20, 23, 55)) }, {}],
        "16 day after to, 00:05"         => [false, -> { log_catch(captured_at_device: Time.zone.local(2026, 9, 21, 0, 5)) }, {}],
        "17 logged by a teammate"        => [true,  -> { log_catch(logged_by_user: teammate) }, {}],
        "18 species_ids empty"           => [false, -> { log_catch }, { species_ids: [] }]
      }

      rows.each do |label, (expected, arrange, query)|
        Catch.delete_all
        arrange.call

        result = points(**query)

        assert_equal (expected ? 1 : 0), result.size, "row #{label}"
      end
    end
  end

  test "points are [latitude, longitude] pairs of Floats and nothing else" do
    log_catch(latitude: 49.123456, longitude: -95.654321)

    result = points

    assert_equal [[49.123456, -95.654321]], result
    assert result.flatten.all? { |value| value.is_a?(Float) }
  end

  test "a coordinate of exactly zero is kept" do
    log_catch(latitude: 0, longitude: 0)
    assert_equal [[0.0, 0.0]], points
  end

  test "one query, and no Catch record is instantiated" do
    3.times { log_catch }
    instantiated = 0
    subscriber = ActiveSupport::Notifications.subscribe("instantiation.active_record") do |*, payload|
      instantiated += payload[:record_count] if payload[:class_name] == "Catch"
    end

    queries = count_queries(/./) { points }

    assert_equal 1, queries
    assert_equal 0, instantiated
  ensure
    ActiveSupport::Notifications.unsubscribe(subscriber)
  end

  test "the order is shuffled, so array position says nothing about when a catch was logged" do
    40.times { |i| log_catch(latitude: 49 + i * 0.001, captured_at_device: Time.zone.local(2026, 9, 10, 12, i)) }

    in_logged_order = Catch.order(:id).pluck(:latitude, :longitude).map { |lat, lng| [lat.to_f, lng.to_f] }
    result = points

    assert_equal in_logged_order.sort, result.sort, "same points"
    assert_not_equal in_logged_order, result, "different order"
  end

  test "a nil club returns nothing" do
    log_catch
    assert_equal [], points(club: nil)
  end

  test "periods keep a catch caught on any day of any of them, ends included" do
    Time.use_zone(ZONE) do
      spring = Catches::HeatMapSeasons.period(2026, :spring)
      ice = Catches::HeatMapSeasons.period(2026, :ice)
      rows = {
        "first day of spring, 00:05" => [true,  Time.zone.local(2026, 5, 1, 0, 5)],
        "last day of spring, 23:55"  => [true,  Time.zone.local(2026, 6, 30, 23, 55)],
        "last day of April"          => [false, Time.zone.local(2026, 4, 30, 23, 55)],
        "first day of summer"        => [false, Time.zone.local(2026, 7, 1, 0, 5)],
        "December, ice 2026"         => [true,  Time.zone.local(2026, 12, 25, 12)],
        "February, ice 2026"         => [true,  Time.zone.local(2027, 2, 10, 12)],
        "last day of ice"            => [true,  Time.zone.local(2027, 3, 31, 23, 55)],
        "first day of April, after"  => [false, Time.zone.local(2027, 4, 1, 0, 5)]
      }

      rows.each do |label, (expected, at)|
        Catch.delete_all
        log_catch(captured_at_device: at)
        assert_equal (expected ? 1 : 0), points(from: nil, to: nil, periods: [spring, ice]).size, label
      end
    end
  end

  test "participants_only keeps the catches of joined members and nobody else's" do
    joined = create(:user, club: @club)
    lurker = create(:user, club: @club)
    gone = create(:user, club: @club)
    [[joined, :joined], [gone, :opted_out]].each do |user, state|
      user.club_memberships.find_by!(club: @club).update!(heat_map_participation: state)
    end
    log_catch(user: joined, latitude: 1.0)
    log_catch(user: lurker, latitude: 2.0)
    log_catch(user: gone, latitude: 3.0)
    log_catch(latitude: 4.0)

    assert_equal [1.0, 2.0, 3.0, 4.0], points.map(&:first).sort
    assert_equal [1.0, 2.0, 3.0, 4.0], points(participants_only: false).map(&:first).sort
    assert_equal [1.0], points(participants_only: true).map(&:first)
  end

  test "an empty list of periods or bands matches nothing, and nil matches everything" do
    log_catch
    assert_equal [], points(from: nil, to: nil, periods: [])
    assert_equal [], points(from: nil, to: nil, length_bands: [])
    assert_equal 1, points(from: nil, to: nil, periods: nil, length_bands: nil).size
  end

  test "periods combine with species and with the date range" do
    log_catch(captured_at_device: Time.zone.local(2026, 9, 10, 12))
    log_catch(species: @pike, captured_at_device: Time.zone.local(2026, 9, 10, 12))
    fall = Catches::HeatMapSeasons.period(2026, :fall)

    assert_equal 1, points(species_ids: [@walleye.id], periods: [fall]).size
    assert_equal 2, points(periods: [fall]).size
    assert_equal 0, points(periods: [fall], to: Date.new(2026, 9, 5)).size
  end

  # 45, 55 and 61 cm are 17.72, 21.65 and 24.02 inches as the column stores
  # them; a fish on a boundary is in the band above it.
  test "length bands: every length lands in exactly one band, on the boundary too" do
    lengths = {
      "under_45" => [10, 17.71],
      "45_55" => [17.72, 20, 21.64],
      "55_61" => [21.65, 23, 24.01],
      "over_61" => [24.02, 30, 45]
    }
    lengths.each_value { |inches| inches.each { |length| log_catch(length_inches: length, latitude: length) } }

    lengths.each do |key, inches|
      assert_equal inches.map(&:to_f).sort, points(length_bands: [key]).map(&:first).sort, key
    end
    assert_equal lengths.values.flatten.size, points(length_bands: lengths.keys).size
    assert_equal lengths.values.flatten.size, points(length_bands: nil).size
  end

  test "length bands combine as OR" do
    log_catch(length_inches: 15, latitude: 1.0)
    log_catch(length_inches: 30, latitude: 2.0)
    log_catch(length_inches: 20, latitude: 3.0)

    assert_equal [1.0, 2.0], points(length_bands: %w[under_45 over_61]).map(&:first).sort
  end
end
