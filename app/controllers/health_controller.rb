class HealthController < ActionController::Base
  def show
    no_store
    ApplicationRecord.with_connection { |connection| connection.select_value("SELECT 1") }
    render plain: "ok\n", status: :ok
  rescue ActiveRecord::ActiveRecordError
    render plain: "unavailable\n", status: :service_unavailable
  end
end
