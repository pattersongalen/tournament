module Catches
  # What a club member can ask of the heat map: one species group (Walleye,
  # tagged walleye included, or Pike), the released years and seasons, and
  # for Walleye the length bands. Nothing a member types can raise or reach
  # past what a site admin has released: only year + season pairs in
  # `released` ever become periods, so a hand-written query string changes
  # nothing.
  class HeatMapMemberFilters
    GROUPS = { "walleye" => "Walleye", "pike" => "Pike" }.freeze

    attr_reader :group, :years, :seasons, :bands, :available_years, :available_seasons

    # `released` is a list of [year, season] pairs; `species` every species.
    def self.from_params(params, released:, species:)
      new(params, released: released, species: species)
    end

    def initialize(params, released:, species:)
      @released = released
      @group = GROUPS.key?(params[:group]) ? params[:group] : "walleye"
      @species = species
      @available_years = released.map(&:first).uniq.sort
      @available_seasons = HeatMapSeasons::SEASONS.select { |season| released.any? { |_year, s| s == season } }
      filtered = params[:filtered].present?
      @years = ticked(params, :years, available_years, filtered) { |value| Integer(value, exception: false) }
      @seasons = ticked(params, :seasons, available_seasons, filtered) do |value|
        value.to_sym if HeatMapSeasons::SEASONS.map(&:to_s).include?(value)
      end
      # The length boxes are only on the page for Walleye, so after a visit
      # to Pike the list is absent: nothing was unticked, every band is on.
      @bands = ticked(params, :lengths, HeatMapLengthBands::KEYS, filtered) { |value| value }
    end

    def walleye?
      group == "walleye"
    end

    def nothing_released?
      @released.empty?
    end

    # The keyword arguments HeatMapPoints takes. Pike has no length bands,
    # and members only ever see the catches of members who joined the map.
    def to_query
      { species_ids: species_ids, periods: periods, participants_only: true,
        length_bands: walleye? && bands.size < HeatMapLengthBands::KEYS.size ? bands : nil }
    end

    private

    def species_ids
      matching = walleye? ? @species.select { |s| s.walleye? || s.tagged_walleye? } : @species.select { |s| s.name.to_s.casecmp?(Species::PIKE_NAME) }
      matching.map(&:id)
    end

    def periods
      @released.select { |year, season| years.include?(year) && seasons.include?(season) }
               .map { |year, season| HeatMapSeasons.period(year, season) }
    end

    # Everything on a first visit or when the list was not sent; once the
    # form has sent it, only what was ticked (none ticked means none shown).
    # The form always sends a blank entry with a list, so unticking every box
    # is told apart from the list being left out.
    def ticked(params, key, allowed, filtered)
      return allowed unless filtered && params.key?(key)

      values = params[key]
      return [] unless values.is_a?(::Array)

      allowed & values.filter_map { |value| yield(value) if value.is_a?(::String) }
    end
  end
end
