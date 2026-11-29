require "test_helper"

class HeatMapParticipationsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @club = create(:club, name: "Heat FC")
    @club.update!(heat_map_enabled: true)
    @member = create(:user, club: @club)
  end

  def participation(user = @member)
    user.club_memberships.find_by!(club: @club).heat_map_participation
  end

  def set_participation(state, user = @member)
    user.club_memberships.find_by!(club: @club).update!(heat_map_participation: state)
  end

  test "everyone starts not joined" do
    assert_equal "not_joined", participation
    assert_equal "not_joined", create(:user, club: @club).club_memberships.first.heat_map_participation
  end

  test "joining" do
    sign_in_as(@member)
    post heat_map_participation_path

    assert_redirected_to heat_map_catches_path
    assert_equal "joined", participation
    follow_redirect!
    assert_select "#heat-map"
  end

  test "opting out takes the catches off the map and the member off the page" do
    set_participation(:joined)
    sign_in_as(@member)
    delete heat_map_participation_path

    assert_redirected_to heat_map_catches_path
    assert_equal "opted_out", participation
    follow_redirect!
    assert_select "#heat-map", 0
    assert_select "#heat-map-opted-out"
  end

  test "once opted out a member cannot join again, however they ask" do
    set_participation(:opted_out)
    sign_in_as(@member)
    post heat_map_participation_path

    assert_redirected_to heat_map_catches_path
    assert_equal "Only a site admin can let you back into the heat map.", flash[:alert]
    assert_equal "opted_out", participation
  end

  test "opting out when not joined does nothing, and opting out twice stays opted out" do
    sign_in_as(@member)
    delete heat_map_participation_path
    assert_equal "not_joined", participation

    set_participation(:opted_out)
    delete heat_map_participation_path
    assert_equal "opted_out", participation
  end

  test "joining twice is harmless" do
    sign_in_as(@member)
    2.times { post heat_map_participation_path }

    assert_equal "joined", participation
  end

  test "it only changes the signed-in member, and cannot be aimed at someone else" do
    other = create(:user, club: @club)
    sign_in_as(@member)
    post heat_map_participation_path, params: { user_id: other.id, id: other.id,
                                                heat_map_participation: "opted_out" }

    assert_equal "joined", participation
    assert_equal "not_joined", participation(other)
  end

  test "it is a 404 while the club's heat map is off" do
    @club.update!(heat_map_enabled: false)
    sign_in_as(@member)

    post heat_map_participation_path
    assert_response :not_found
    delete heat_map_participation_path
    assert_response :not_found
    assert_equal "not_joined", participation
  end

  test "a signed-out visitor is sent to sign in" do
    post heat_map_participation_path
    assert_redirected_to new_session_path
    delete heat_map_participation_path
    assert_redirected_to new_session_path
  end

  test "a member with no club gets a 404" do
    sign_in_as(create(:user, club: nil))
    post heat_map_participation_path
    assert_response :not_found
  end

  test "a site admin can join and opt out like anyone, but always sees the map" do
    admin = create(:user, club: @club, admin: true)
    sign_in_as(admin)
    get heat_map_catches_path
    assert_select "#heat-map"

    post heat_map_participation_path
    assert_equal "joined", participation(admin)
    delete heat_map_participation_path
    assert_equal "opted_out", participation(admin)
    get heat_map_catches_path
    assert_select "#heat-map"
  end

  private

  def sign_in_as(user)
    token = SignInToken.issue!(user: user)
    get consume_session_path(token: token.token)
  end
end
