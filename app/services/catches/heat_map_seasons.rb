module Catches
  # The fishing seasons the heat map is cut into. A catch belongs to a season
  # by the day it was caught; April belongs to none. Ice runs across New Year
  # and counts toward the year it started, so "2026 Ice" is Dec 1, 2026 to
  # Mar 31, 2027.
  module HeatMapSeasons
    SEASONS = %i[spring summer fall ice].freeze
    LABELS = { spring: "Spring", summer: "Summer", fall: "Fall", ice: "Ice" }.freeze
    # Start month, start day, end month, end day.
    DATES = {
      spring: [5, 1, 6, 30],
      summer: [7, 1, 8, 31],
      fall: [9, 1, 11, 30],
      ice: [12, 1, 3, 31]
    }.freeze
    # The month ice season ends in (March): earlier months belong to the ice
    # season that started the year before.
    ICE_ENDS_IN = DATES.fetch(:ice).last(2).first
    SPANS = {
      spring: "May 1 – Jun 30", summer: "Jul 1 – Aug 31",
      fall: "Sep 1 – Nov 30", ice: "Dec 1 – Mar 31"
    }.freeze

    # The days a season covers for the year it started in.
    def self.period(year, season)
      start_month, start_day, end_month, end_day = DATES.fetch(season)
      end_year = end_month < start_month ? year + 1 : year
      ::Date.new(year, start_month, start_day)..::Date.new(end_year, end_month, end_day)
    end

    # The years a site admin can release for a club: from its first catch (or
    # this year, if that is earlier) through next year, so the coming season
    # is ready to release before it starts. A catch in January to March is in
    # the ice season that began the year before, so that year is offered too.
    def self.years_for(club, today: ::Date.current)
      members = ::ClubMembership.where(club_id: club.id).select(:user_id)
      first_caught_at = ::Catch.where(user_id: members).minimum(:captured_at_device)&.in_time_zone
      first_catch = first_caught_at && (first_caught_at.month <= ICE_ENDS_IN ? first_caught_at.year - 1 : first_caught_at.year)
      first = [club.heat_map_releases.minimum(:year), first_catch, today.year].compact.min
      (first..today.year + 1).to_a
    end
  end
end
