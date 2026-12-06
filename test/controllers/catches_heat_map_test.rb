require "test_helper"

class CatchesHeatMapTest < ActionDispatch::IntegrationTest
  setup do
    # Early summer 2026: the relative dates below (10 days ago, 40 days ago)
    # fall in spring 2026, the one season released to members.
    travel_to Time.zone.local(2026, 7, 1, 12)
    @club = create(:club, name: "Heat FC")
    @club.heat_map_releases.create!(year: 2026, season: :spring)
    @club.update!(heat_map_enabled: true)
    @member = create(:user, club: @club, name: "Viewer Vic")
    @angler = create(:user, club: @club, name: "Secretive Sam")
    @walleye = create(:species, name: "Walleye")
    @pike = create(:species, name: "Pike")
    @site_admin = create(:user, club: @club, admin: true, name: "Admin Ada")
    # Everyone starts not joined; most tests below are about the joined map.
    [@member, @angler].each { |user| join(user) }
  end

  def join(user, state = :joined)
    user.club_memberships.find_by!(club: @club).update!(heat_map_participation: state)
  end

  def log_catch(**overrides)
    attrs = { user: @angler, species: @walleye, length_inches: 20, status: :synced,
              latitude: 49.76, longitude: -95.19, captured_at_device: 10.days.ago }.merge(overrides)
    create(:catch, **attrs)
  end

  def points_on_page
    JSON.parse(css_select("#heat-map").first["data-heat-map-points-value"])
  end

  test "access: who can open the page, by club switch" do
    organizer = create(:user, club: @club, role: :organizer)
    join(organizer)

    { "member" => @member, "organizer" => organizer, "site admin" => @site_admin }.each do |label, user|
      sign_in_as(user)

      @club.update!(heat_map_enabled: true)
      get heat_map_catches_path
      assert_response :success, "#{label}, switch on"

      @club.update!(heat_map_enabled: false)
      get heat_map_catches_path
      assert_response :not_found, "#{label}, switch off"
    end
  end

  test "a signed-out visitor is sent to sign in" do
    get heat_map_catches_path
    assert_redirected_to new_session_path
  end

  test "a member with no club gets a 404" do
    sign_in_as(create(:user, club: nil))
    get heat_map_catches_path
    assert_response :not_found
  end

  # Review Focus 4.
  test "turning the switch off removes the page and the Fishing map button" do
    sign_in_as(@member)

    get map_catches_path
    assert_select "a[href=?]", heat_map_catches_path, text: "Club heat map"
    get heat_map_catches_path
    assert_response :success

    @club.update!(heat_map_enabled: false)

    get map_catches_path
    assert_select "a[href=?]", heat_map_catches_path, 0
    get heat_map_catches_path
    assert_response :not_found
  end

  test "the page shows other members' catches at their exact coordinates" do
    log_catch(latitude: 49.123456, longitude: -95.654321)
    sign_in_as(@member)
    get heat_map_catches_path

    assert_response :success
    assert_select "h1", text: "Club heat map"
    assert_equal [[49.123456, -95.654321]], points_on_page
    assert_select "#heat-map-count", text: "Showing 1 catch"
  end

  test "the count is pluralised" do
    2.times { log_catch }
    sign_in_as(@member)
    get heat_map_catches_path

    assert_select "#heat-map-count", text: "Showing 2 catches"
  end

  test "the map carries the club's saved display options" do
    @club.update!(heat_map_radius: 40, heat_map_blur: 10, heat_map_max: 8, heat_map_min_opacity: 45)
    log_catch
    sign_in_as(@member)
    get heat_map_catches_path

    options = JSON.parse(css_select("#heat-map").first["data-heat-map-options-value"])
    assert_equal({ "radius" => 40, "blur" => 10, "max" => 8, "minOpacity" => 0.45 }, options)
  end

  test "nothing but coordinates reaches the browser" do
    caught = log_catch(note: "UNIQUE-NOTE-TEXT", length_inches: 23.75, latitude: 49.5, longitude: -95.5)
    sign_in_as(@member)
    get heat_map_catches_path

    assert_not_includes response.body, "Secretive Sam"
    assert_not_includes response.body, "UNIQUE-NOTE-TEXT"
    assert_not_includes response.body, "23.75"
    assert_not_includes response.body, catch_path(caught)
    assert_select "#heat-map img", 0
    assert points_on_page.all? { |point| point.size == 2 }, "each point is exactly [lat, lng]"
  end

  test "another club's catches never appear" do
    other = create(:club)
    log_catch(user: create(:user, club: other), latitude: 10.0, longitude: 10.0)
    log_catch(latitude: 49.0, longitude: -95.0)
    sign_in_as(@member)
    get heat_map_catches_path

    assert_equal [[49.0, -95.0]], points_on_page
  end

  test "a site admin can narrow the points with each filter" do
    log_catch(species: @walleye, length_inches: 15, latitude: 1.0, captured_at_device: 5.days.ago)
    log_catch(species: @walleye, length_inches: 25, latitude: 2.0, captured_at_device: 40.days.ago)
    log_catch(species: @pike,    length_inches: 30, latitude: 3.0, captured_at_device: 5.days.ago)
    sign_in_as(@site_admin)

    lats = ->(params) {
      get heat_map_catches_path, params: params
      assert_response :success
      points_on_page.map(&:first).sort
    }

    assert_equal [1.0, 2.0, 3.0], lats.call({})
    assert_equal [3.0], lats.call(filtered: "1", species: [@pike.id])
    assert_equal [2.0, 3.0], lats.call(min_length: "20")
    assert_equal [1.0], lats.call(max_length: "20")
    assert_equal [1.0, 3.0], lats.call(from: 10.days.ago.to_date.iso8601, to: Date.current.iso8601)
    assert_equal [2.0], lats.call(filtered: "1", species: [@walleye.id], min_length: "20")
  end

  # Members and organizers alike choose Walleye (tagged walleye included) or
  # Pike, and nothing else, whatever the query string asks for.
  test "members and organizers see Walleye with tagged walleye by default, Pike on request, nothing else" do
    tagged = create(:species, name: Species::TAGGED_WALLEYE_NAME)
    perch = create(:species, name: "Perch")
    log_catch(species: @walleye, latitude: 1.0)
    log_catch(species: @pike,    latitude: 2.0)
    log_catch(species: tagged,   latitude: 3.0, tag_number: "X1795")
    log_catch(species: perch,    latitude: 4.0)
    organizer = create(:user, club: @club, role: :organizer)
    join(organizer)

    { "member" => @member, "organizer" => organizer }.each do |label, user|
      sign_in_as(user)
      {
        {} => [1.0, 3.0],
        { group: "walleye" } => [1.0, 3.0],
        { group: "pike" } => [2.0],
        { group: "perch" } => [1.0, 3.0],
        { group: ["pike"] } => [1.0, 3.0],
        # The admin's own species boxes mean nothing to a member.
        { filtered: "1", species: [@pike.id, perch.id] } => [1.0, 3.0],
        { filtered: "1", group: "pike", species: [@walleye.id] } => [2.0]
      }.each do |params, expected|
        get heat_map_catches_path, params: params
        assert_response :success
        assert_equal expected, points_on_page.map(&:first).sort, "#{label}, #{params.inspect}"
      end
    end
  end

  test "members and organizers get a Walleye or Pike button, and none of the admin's other filters" do
    organizer = create(:user, club: @club, role: :organizer)
    join(organizer)

    { "member" => @member, "organizer" => organizer }.each do |label, user|
      sign_in_as(user)
      get heat_map_catches_path

      assert_select "input[name='species[]']", 0, label
      assert_select "input[name=min_length]", 0, label
      assert_select "input[name=max_length]", 0, label
      assert_select "input[type=date]", 0, label
      assert_select "#heat-map-species button[name=group]", 2, label
      assert_select "#heat-map-species button[value=walleye][aria-pressed=true]", 1, label
      assert_select "#heat-map-species button[value=pike][aria-pressed=false]", 1, label
    end

    get heat_map_catches_path, params: { group: "pike" }
    assert_select "#heat-map-species button[value=pike][aria-pressed=true]", 1
    assert_select "#heat-map-species button[value=walleye][aria-pressed=false]", 1
  end

  test "a member only gets the years and seasons a site admin has released" do
    log_catch(latitude: 1.0, captured_at_device: Time.zone.local(2026, 6, 10))   # spring 2026
    log_catch(latitude: 2.0, captured_at_device: Time.zone.local(2026, 7, 10))   # summer 2026
    log_catch(latitude: 3.0, captured_at_device: Time.zone.local(2026, 4, 20))   # April: no season
    log_catch(latitude: 4.0, captured_at_device: Time.zone.local(2027, 5, 10))   # spring 2027
    sign_in_as(@member)

    get heat_map_catches_path
    assert_equal [1.0], points_on_page.map(&:first)
    assert_select "input[name='years[]'][value='2026']", 1
    assert_select "input[name='years[]'][value='2027']", 0
    assert_select "input[name='seasons[]'][value=spring]", 1
    assert_select "input[name='seasons[]'][value=summer]", 0
    assert_select "input[name='seasons[]'][value=ice]", 0

    # Asking for what is not released changes nothing.
    get heat_map_catches_path, params: { filtered: "1", years: ["2026", "2027"], seasons: %w[spring summer ice fall] }
    assert_equal [1.0], points_on_page.map(&:first)

    @club.heat_map_releases.create!(year: 2026, season: :summer)
    get heat_map_catches_path
    assert_equal [1.0, 2.0], points_on_page.map(&:first).sort
    assert_select "input[name='seasons[]'][value=summer]", 1

    @club.heat_map_releases.create!(year: 2027, season: :spring)
    get heat_map_catches_path
    assert_equal [1.0, 2.0, 4.0], points_on_page.map(&:first).sort
    assert_select "input[name='years[]'][value='2027']", 1
  end

  test "a member picks years and seasons: ticked pairs only, and unticking everything shows none" do
    @club.heat_map_releases.create!(year: 2026, season: :summer)
    @club.heat_map_releases.create!(year: 2027, season: :spring)
    log_catch(latitude: 1.0, captured_at_device: Time.zone.local(2026, 6, 10))
    log_catch(latitude: 2.0, captured_at_device: Time.zone.local(2026, 7, 10))
    log_catch(latitude: 4.0, captured_at_device: Time.zone.local(2027, 5, 10))
    sign_in_as(@member)

    lats = ->(params) {
      get heat_map_catches_path, params: { filtered: "1" }.merge(params)
      assert_response :success
      points_on_page.map(&:first).sort
    }

    assert_equal [1.0], lats.call(years: ["", "2026"], seasons: ["", "spring"])
    assert_equal [1.0, 4.0], lats.call(years: ["", "2026", "2027"], seasons: ["", "spring"])
    assert_equal [1.0, 2.0, 4.0], lats.call(years: ["", "2026", "2027"], seasons: ["", "spring", "summer"])
    assert_equal [], lats.call(years: [""], seasons: ["", "spring"])
    assert_equal [], lats.call(years: ["", "2026"], seasons: [""])
    assert_select "#heat-map-count", text: "Showing 0 catches"
  end

  test "ice belongs to the year it started: a February catch is in the ice of the year before" do
    @club.heat_map_releases.create!(year: 2026, season: :ice)
    log_catch(latitude: 1.0, captured_at_device: Time.zone.local(2026, 12, 20))
    log_catch(latitude: 2.0, captured_at_device: Time.zone.local(2027, 2, 14))
    log_catch(latitude: 3.0, captured_at_device: Time.zone.local(2026, 2, 14))
    sign_in_as(@member)

    get heat_map_catches_path, params: { filtered: "1", years: ["", "2026"], seasons: ["", "ice"] }
    assert_equal [1.0, 2.0], points_on_page.map(&:first).sort
  end

  test "Walleye length bands narrow the map; Pike has none" do
    log_catch(length_inches: 17.0, latitude: 1.0)    # under 45 cm
    log_catch(length_inches: 18.0, latitude: 2.0)    # 45 - 55
    log_catch(length_inches: 22.0, latitude: 3.0)    # 55 - 61
    log_catch(length_inches: 25.0, latitude: 4.0)    # over 61
    log_catch(species: @pike, length_inches: 25.0, latitude: 5.0)
    sign_in_as(@member)

    get heat_map_catches_path
    assert_equal [1.0, 2.0, 3.0, 4.0], points_on_page.map(&:first).sort
    assert_select "input[name='lengths[]'][checked]", Catches::HeatMapLengthBands::KEYS.size
    assert_select "label", text: "Under 45 cm"
    assert_select "label", text: "61 cm and over"

    {
      %w[under_45] => [1.0],
      %w[45_55] => [2.0],
      %w[55_61 over_61] => [3.0, 4.0],
      [] => []
    }.each do |bands, expected|
      get heat_map_catches_path, params: { filtered: "1", lengths: [""] + bands }
      assert_equal expected, points_on_page.map(&:first).sort, bands.inspect
    end

    get heat_map_catches_path, params: { group: "pike" }
    assert_equal [5.0], points_on_page.map(&:first)
    assert_select "input[name='lengths[]']", 0
    # Back to Walleye from Pike: no length list was on the page, so none is unticked.
    get heat_map_catches_path, params: { filtered: "1", group: "walleye", years: ["", "2026"], seasons: ["", "spring"] }
    assert_equal [1.0, 2.0, 3.0, 4.0], points_on_page.map(&:first).sort
  end

  test "members have no date or length range: those params change nothing" do
    log_catch(length_inches: 15, latitude: 1.0, captured_at_device: 5.days.ago)
    log_catch(length_inches: 25, latitude: 2.0, captured_at_device: 40.days.ago)
    sign_in_as(@member)

    get heat_map_catches_path, params: { min_length: "20", max_length: "21", from: "2026-06-25", to: "2026-06-30" }
    assert_equal [1.0, 2.0], points_on_page.map(&:first).sort
  end

  test "nothing released gives members an empty map and a message, not a form" do
    @club.heat_map_releases.delete_all
    log_catch
    sign_in_as(@member)
    get heat_map_catches_path

    assert_response :success
    assert_equal [], points_on_page
    assert_select "#heat-map-none-released"
    assert_select "#heat-map[data-heat-map-empty-value=?]", "No heat map data has been released yet."
    assert_select "input[name='years[]']", 0
    assert_select "#heat-map-species button", 2

    # A site admin still sees everything, released or not.
    sign_in_as(@site_admin)
    get heat_map_catches_path
    assert_equal 1, points_on_page.size
  end

  test "a member who has not joined gets the join page: no map, no points, no filters" do
    log_catch(latitude: 49.123456, longitude: -95.654321)
    newcomer = create(:user, club: @club, name: "Newcomer Nat")
    sign_in_as(newcomer)
    get heat_map_catches_path

    assert_response :success
    assert_select "#heat-map-join"
    assert_select "button", text: "Join the heat map"
    assert_select "#heat-map", 0
    assert_select "form[method=get]", 0
    assert_select "input[name='years[]']", 0
    assert_not_includes response.body, "49.123456"
    assert_not_includes response.body, "Secretive Sam"
  end

  test "a member who opted out gets a note, not the map or a way back in" do
    log_catch
    opted_out = create(:user, club: @club)
    join(opted_out, :opted_out)
    sign_in_as(opted_out)
    get heat_map_catches_path

    assert_response :success
    assert_select "#heat-map-opted-out", text: /Only a site admin can let you back in/
    assert_select "#heat-map", 0
    assert_select "button", text: "Join the heat map", count: 0
  end

  test "organizers have to join too" do
    organizer = create(:user, club: @club, role: :organizer)
    log_catch
    sign_in_as(organizer)
    get heat_map_catches_path
    assert_select "#heat-map-join"
    assert_select "#heat-map", 0

    join(organizer)
    get heat_map_catches_path
    assert_select "#heat-map"
    assert_equal 1, points_on_page.size
  end

  test "a site admin on a phone gets the members' controls and every catch, without having to join" do
    phone = { "User-Agent" => "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) Mobile/15E148" }
    lurker = create(:user, club: @club)
    log_catch(latitude: 1.0)
    log_catch(user: lurker, latitude: 2.0)

    sign_in_as(@site_admin)
    get heat_map_catches_path, headers: phone
    assert_select "#heat-map-species button[name=group]", 2
    assert_select "input[name='species[]']", 0
    assert_select "#heat-map-opt-out", 0
    assert_equal [1.0, 2.0], points_on_page.map(&:first).sort

    get heat_map_catches_path
    assert_select "input[name='species[]']"
  end

  test "members see only the catches of members who joined; a site admin sees everyone's" do
    lurker = create(:user, club: @club)
    gone = create(:user, club: @club)
    join(gone, :opted_out)
    log_catch(latitude: 1.0)
    log_catch(user: lurker, latitude: 2.0)
    log_catch(user: gone, latitude: 3.0)

    sign_in_as(@member)
    get heat_map_catches_path
    assert_equal [1.0], points_on_page.map(&:first)

    sign_in_as(@site_admin)
    get heat_map_catches_path
    assert_equal [1.0, 2.0, 3.0], points_on_page.map(&:first).sort

    join(lurker)
    sign_in_as(@member)
    get heat_map_catches_path
    assert_equal [1.0, 2.0], points_on_page.map(&:first).sort
  end

  test "joined members get an opt out button; the join page and admins' map do not" do
    sign_in_as(@member)
    get heat_map_catches_path
    assert_select "#heat-map-opt-out button", text: "Opt out of the heat map"

    sign_in_as(@site_admin)
    get heat_map_catches_path
    assert_select "#heat-map"
    assert_select "#heat-map-opt-out", 0
  end

  test "another club's releases never reach a member" do
    create(:club).heat_map_releases.create!(year: 2027, season: :ice)
    sign_in_as(@member)
    get heat_map_catches_path

    assert_select "input[name='years[]'][value='2027']", 0
    assert_select "input[name='seasons[]'][value=ice]", 0
  end

  test "a site admin can filter by year, season and length band, and April stays in until narrowed" do
    log_catch(latitude: 1.0, length_inches: 17.0, captured_at_device: Time.zone.local(2026, 4, 20))   # April
    log_catch(latitude: 2.0, length_inches: 18.0, captured_at_device: Time.zone.local(2026, 6, 10))   # spring
    log_catch(latitude: 3.0, length_inches: 25.0, captured_at_device: Time.zone.local(2026, 6, 20))   # spring
    sign_in_as(@site_admin)

    lats = ->(params) {
      get heat_map_catches_path, params: { filtered: "1" }.merge(params)
      assert_response :success
      points_on_page.map(&:first).sort
    }
    all_species = [@walleye.id, @pike.id]
    seasons = [""] + Catches::HeatMapSeasons::SEASONS.map(&:to_s)
    years = ["", "2026", "2027"]

    assert_equal [1.0, 2.0, 3.0], lats.call(species: all_species, years: years, seasons: seasons)
    assert_equal [2.0, 3.0], lats.call(species: all_species, years: years, seasons: ["", "spring"])
    assert_equal [], lats.call(species: all_species, years: ["", "2027"], seasons: seasons)
    assert_equal [2.0], lats.call(species: all_species, lengths: ["", "45_55"])
    assert_equal [1.0], lats.call(species: all_species, lengths: ["", "under_45"])
    assert_equal [], lats.call(species: all_species, lengths: [""])
  end

  test "a site admin sees year, season and length boxes for every year on offer" do
    sign_in_as(@site_admin)
    get heat_map_catches_path

    assert_select "#heat-map-years input[name='years[]'][value='2026'][checked]", 1
    assert_select "#heat-map-years input[name='years[]'][value='2027'][checked]", 1
    assert_select "#heat-map-seasons input[name='seasons[]'][checked]", 4
    assert_select "#heat-map-lengths input[name='lengths[]'][checked]", 4
    assert_select "input[name='species[]']", 2
    assert_select "input[name=min_length]", 1
    assert_select "input[type=date][name=from]", 1
    assert_select "#heat-map-species button", 0
  end

  test "a site admin unticking every species shows the empty state, not everything" do
    log_catch
    sign_in_as(@site_admin)
    get heat_map_catches_path, params: { filtered: "1" }

    assert_response :success
    assert_equal [], points_on_page
    assert_select "#heat-map[data-heat-map-empty-value=?]", "No catches match these filters."
    assert_select "#heat-map-count", text: "Showing 0 catches"
  end

  test "the form reflects the filters a site admin has in use" do
    sign_in_as(@site_admin)
    get heat_map_catches_path, params: { filtered: "1", species: [@pike.id], min_length: "18.5",
                                         from: "2026-05-01", to: "2026-06-15" }

    assert_select "form[method=get][action=?]", heat_map_catches_path
    assert_select "input[type=hidden][name=filtered][value='1']"
    assert_select "input[type=checkbox][name='species[]'][value='#{@pike.id}'][checked]", 1
    assert_select "input[type=checkbox][name='species[]'][value='#{@walleye.id}'][checked]", 0
    assert_select "input[name=min_length][value='18.5']"
    assert_select "input[name=max_length]" do |inputs|
      assert_nil inputs.first["value"]
    end
    assert_select "input[type=date][name=from][value='2026-05-01']"
    assert_select "input[type=date][name=to][value='2026-06-15']"
  end

  # Review Focus 1 and 2.
  test "malformed and extreme params never cause an error" do
    log_catch
    sign_in_as(@member)
    [
      { species: @walleye.id.to_s, filtered: "1" },
      { from: ["2026-05-01"], to: { x: "y" } },
      { min_length: { a: "1" }, max_length: ["1"] },
      { min_length: "1e400", max_length: "NaN" },
      { min_length: "-5", max_length: "99999999999999999999" },
      { from: "banana", to: "2026-02-31" },
      { filtered: "1", species: ["banana", "-1", "999999999999999999999"] }
    ].each do |params|
      get heat_map_catches_path, params: params
      assert_response :success, params.inspect
    end
  end

  test "the Fishing map keeps showing only the member's own catches" do
    log_catch(user: @angler, latitude: 49.111, captured_at_device: Time.current)
    sign_in_as(@member)
    get map_catches_path

    assert_response :success
    assert_not_includes response.body, "49.111"
  end

  private

  def sign_in_as(user)
    token = SignInToken.issue!(user: user)
    get consume_session_path(token: token.token)
  end
end
