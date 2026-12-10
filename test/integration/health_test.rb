require "test_helper"

class HealthTest < ActionDispatch::IntegrationTest
  test "signed-out readiness requests are not cached" do
    get "/up"

    assert_response :ok
    assert_equal "ok\n", response.body
    assert_equal "no-store", response.headers["Cache-Control"]
    assert_nil response.headers["Set-Cookie"]
  end

  test "database connection failure reports unavailable without internal details" do
    failure = -> { raise ActiveRecord::ConnectionNotEstablished, "private details" }
    with_class_method_stub(ApplicationRecord, :with_connection, failure) do
      get "/up"
    end

    assert_response :service_unavailable
    assert_equal "unavailable\n", response.body
    assert_equal "no-store", response.headers["Cache-Control"]
  end
end
