module Catches
  # Turns the heat map page's query params into safe filter values. Nothing a
  # member types can raise: an invalid value falls back to its default, and a
  # reversed range is swapped. This is the site admin's full set; members get
  # HeatMapMemberFilters.
  class HeatMapFilters
    DEFAULT_SPAN = 12.months
    # catches.length_inches is decimal(5,2); anything above this cannot match
    # and a larger number would overflow the comparison.
    LENGTH_CAP = 999.0

    attr_reader :species_ids, :min_length, :max_length, :from, :to, :years, :seasons, :bands

    # `years` are the years the page offers as boxes.
    def self.from_params(params, species:, today: ::Date.current, years: [])
      new(params, species: species, today: today, years: years)
    end

    def initialize(params, species:, today:, years: [])
      @available_years = years
      @species_ids = parse_species(params, species)
      @min_length, @max_length = [parse_length(params[:min_length]), parse_length(params[:max_length])]
      @min_length, @max_length = @max_length, @min_length if @min_length && @max_length && @min_length > @max_length
      @from = parse_date(params[:from]) || (today - DEFAULT_SPAN)
      @to = parse_date(params[:to]) || today
      @from, @to = @to, @from if @from > @to
      filtered = params[:filtered].present?
      @years = ticked(params, :years, years, filtered) { |value| Integer(value, exception: false) }
      @seasons = ticked(params, :seasons, HeatMapSeasons::SEASONS, filtered) do |value|
        value.to_sym if HeatMapSeasons::SEASONS.map(&:to_s).include?(value)
      end
      @bands = ticked(params, :lengths, HeatMapLengthBands::KEYS, filtered) { |value| value }
    end

    # Ticking every year and every season is no restriction at all, so it also
    # keeps the catches that belong to no season (April). Likewise for bands.
    def to_query
      { species_ids: species_ids, min_length: min_length, max_length: max_length, from: from, to: to,
        periods: periods, length_bands: bands.size == HeatMapLengthBands::KEYS.size ? nil : bands }
    end

    private

    def periods
      return nil if years.size == @available_years.size && seasons.size == HeatMapSeasons::SEASONS.size

      years.product(seasons).map { |year, season| HeatMapSeasons.period(year, season) }
    end

    # The form sends a hidden filtered=1. With it, the ticked boxes are the
    # whole truth (none ticked means none shown). Without it, this is a first
    # visit and every species is on.
    def parse_species(params, species)
      all_ids = species.map(&:id)
      return all_ids if params[:filtered].blank?

      ticked = params[:species]
      return [] unless ticked.is_a?(::Array)

      all_ids & ticked.filter_map { |value| Integer(value, exception: false) if value.is_a?(::String) }
    end

    # Same rule as species, for a list of boxes: everything on a first visit,
    # and only what was ticked once the form has been sent. The form always
    # sends a blank entry with the list, so a link that leaves the list out
    # altogether (an older bookmark) is told apart from every box unticked.
    def ticked(params, key, allowed, filtered)
      return allowed unless filtered && params.key?(key)

      values = params[key]
      return [] unless values.is_a?(::Array)

      allowed & values.filter_map { |value| yield(value) if value.is_a?(::String) }
    end

    def parse_length(value)
      return nil unless value.is_a?(::String)

      number = Float(value.strip, exception: false)
      return nil if number.nil? || !number.finite? || number.negative?

      [number, LENGTH_CAP].min
    end

    def parse_date(value)
      return nil unless value.is_a?(::String) && value.match?(/\A\d{4}-\d{2}-\d{2}\z/)

      ::Date.strptime(value, "%Y-%m-%d")
    rescue ::Date::Error
      nil
    end
  end
end
