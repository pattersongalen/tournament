require "test_helper"

class Api::OfflineTelemetryControllerTest < ActionDispatch::IntegrationTest
  setup do
    club = create(:club)
    @user = create(:user, club: club)
    @event = { id: SecureRandom.uuid, reason: "header_timeout", route: "tournament",
      occurred_at: Time.current.utc.iso8601(3), elapsed_ms: 6001, deadline_ms: 6000, app_build: "test-build+ci" }
  end

  test "acknowledges repeat delivery without storing another event" do
    sign_in
    assert_difference "OfflineNavigationEvent.count", 1 do
      2.times do
        post "/api/offline_telemetry", params: { events: [ @event ] }, as: :json
        assert_response :no_content
      end
    end
    record = OfflineNavigationEvent.find_by!(event_id: @event[:id])
    assert_equal @event[:reason], record.reason
    assert_equal @event[:elapsed_ms], record.elapsed_ms
    assert_equal @event[:route], record.route
    assert_equal @event[:app_build], record.app_build
  end

  test "rejects an arbitrary route and writes none of the batch" do
    sign_in
    assert_no_difference "OfflineNavigationEvent.count" do
      post "/api/offline_telemetry", params: { events: [ @event, @event.merge(route: "/session/secret") ] }, as: :json
      assert_response :unprocessable_entity
    end
  end

  test "requires an authenticated session" do
    post "/api/offline_telemetry", params: { events: [ @event ] }, as: :json
    assert_response :unauthorized
  end

  test "requires the signed-in session's CSRF token" do
    controller = Api::OfflineTelemetryController
    previous = controller.allow_forgery_protection
    controller.allow_forgery_protection = true
    sign_in

    assert_no_difference "OfflineNavigationEvent.count" do
      post "/api/offline_telemetry", params: { events: [ @event ] }, as: :json
      assert_response :unauthorized
    end

    get "/api/session", headers: { "Accept" => "application/json" }
    csrf_token = response.parsed_body.fetch("csrf_token")
    assert_difference "OfflineNavigationEvent.count", 1 do
      post "/api/offline_telemetry", params: { events: [ @event ] }, as: :json,
        headers: { "X-CSRF-Token" => csrf_token }
      assert_response :no_content
    end
  ensure
    controller.allow_forgery_protection = previous
  end

  private

  def sign_in
    token = SignInToken.issue!(user: @user)
    get consume_session_path(token: token.token)
  end
end
