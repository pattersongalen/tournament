class Api::OfflineTelemetryController < Api::BaseController
  rate_limit to: 12, within: 1.minute, by: -> { current_user.id }, only: :create

  def create
    events = request.request_parameters["events"]
    return head :unprocessable_entity unless events.is_a?(Array) && events.size.between?(1, 20)

    received_at = Time.current
    rows = events.map { |event| event_row(event, received_at) }
    return head :unprocessable_entity if rows.any?(&:nil?)

    OfflineNavigationEvent.insert_all(rows, unique_by: :event_id)
    head :no_content
  end

  private

  def event_row(event, received_at)
    return unless event.is_a?(Hash)

    id, reason, route, build, occurred, elapsed, deadline = event.values_at(
      "id", "reason", "route", "app_build", "occurred_at", "elapsed_ms", "deadline_ms"
    )
    return unless id.is_a?(String) && id.match?(/\A[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\z/)
    return unless OfflineNavigationEvent::REASONS.include?(reason) && OfflineNavigationEvent::ROUTES.include?(route)
    return unless build.is_a?(String) && build.match?(/\A[A-Za-z0-9._+-]{1,80}\z/)
    return unless occurred.is_a?(String) && occurred.match?(/\A20[0-9]{2}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}\.[0-9]{3}Z\z/)
    return unless elapsed.is_a?(Integer) && elapsed.between?(0, 2_147_483_647)
    return unless deadline.is_a?(Integer) && deadline.between?(1, 60_000)

    { event_id: id, reason: reason, route: route, app_build: build,
      occurred_at: Time.iso8601(occurred), elapsed_ms: elapsed, deadline_ms: deadline, received_at: received_at }
  rescue ArgumentError
    nil
  end
end
