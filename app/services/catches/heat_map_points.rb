module Catches
  # The club heat map's points: the EXACT coordinates of the club's catches.
  # This is the one deliberate exception to the coordinate fuzzing used
  # everywhere else, so what leaves this method is coordinates and nothing
  # more — no ids, names, times or lengths — and in shuffled order, so a
  # point's position cannot be matched to when a catch was logged.
  #
  # Every narrowing option is optional and they combine with AND. `periods`
  # (date ranges) and `length_bands` (HeatMapLengthBands keys) each match a
  # catch that falls in ANY of their entries; an empty list matches nothing.
  # `participants_only` keeps only the catches of members who joined the map.
  class HeatMapPoints
    def self.call(club:, species_ids:, from: nil, to: nil, min_length: nil, max_length: nil,
                  periods: nil, length_bands: nil, participants_only: false)
      return [] if club.nil? || species_ids.empty?
      return [] if periods&.empty? || length_bands&.empty?

      memberships = ::ClubMembership.with_active_user.where(club_id: club.id)
      # Members see only the catches of members who joined the heat map; a
      # site admin sees the whole club.
      memberships = memberships.where(heat_map_participation: :joined) if participants_only
      members = memberships.select("club_memberships.user_id")

      scope = ::Catch.where(user_id: members)
                     .where.not(latitude: nil)
                     .where.not(longitude: nil)
                     .where.not(status: :disqualified)
                     .where(species_id: species_ids)
      # captured_at_device holds UTC. Comparing against the local day's first
      # and last instants lets Rails do the zone conversion; no SQL AT TIME ZONE.
      scope = scope.where(captured_at_device: from.in_time_zone.beginning_of_day..) if from
      scope = scope.where(captured_at_device: ..to.in_time_zone.end_of_day) if to
      scope = scope.where(in_any_period(periods)) if periods
      scope = scope.where(in_any_band(length_bands)) if length_bands
      scope = scope.where(length_inches: min_length..) if min_length
      scope = scope.where(length_inches: ..max_length) if max_length

      scope.pluck(:latitude, :longitude).map { |lat, lng| [lat.to_f, lng.to_f] }.shuffle
    end

    def self.in_any_period(periods)
      column = ::Catch.arel_table[:captured_at_device]
      periods.map { |period| column.between(period.begin.in_time_zone.beginning_of_day..period.end.in_time_zone.end_of_day) }
             .reduce(:or)
    end

    def self.in_any_band(keys)
      column = ::Catch.arel_table[:length_inches]
      keys.map do |key|
        lower, upper = HeatMapLengthBands.inch_range(key)
        [lower && column.gteq(lower), upper && column.lt(upper)].compact.reduce(:and)
      end.reduce(:or)
    end
    private_class_method :in_any_period, :in_any_band
  end
end
