class OfflineNavigationEvent < ApplicationRecord
  REASONS = %w[header_timeout fetch_failed].freeze
  ROUTES = %w[home tournament catch sign_in management rules other].freeze
end
