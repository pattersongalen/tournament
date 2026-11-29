# Site-admin control of a club's heat map: the on/off switch, which fishing
# seasons members may see, and the heat layer's display tuning with a live
# preview on the club's own catches. The site-admin gate and @foreign_club
# come from Admin::Clubs::BaseController.
class Admin::Clubs::HeatMapsController < Admin::Clubs::BaseController
  def edit
    load_preview
  end

  def update
    # One transaction: the settings and the released seasons save together or
    # not at all.
    saved = Club.transaction { @foreign_club.update(heat_map_params).tap { |ok| sync_releases if ok } }
    if saved
      redirect_to admin_club_path(@foreign_club), notice: "Heat map settings saved."
    else
      # Keep the messages, drop the rejected values: the sliders and the
      # preview go back to what is saved.
      @errors = @foreign_club.errors.full_messages
      @foreign_club.restore_attributes
      load_preview
      render :edit, status: :unprocessable_entity
    end
  end

  private

  def heat_map_params
    params.require(:club).permit(:heat_map_enabled, *Club::HEAT_MAP_RANGES.keys)
  end

  # The form posts the ticked boxes as "2026-spring", always with a blank
  # entry, so unticking every box is told apart from a request that does not
  # mention releases at all (which leaves them alone). Only the offered years
  # and the four seasons are honoured.
  def sync_releases
    return unless params[:club].key?(:released)

    seasons = Catches::HeatMapSeasons::SEASONS
    wanted = Array(params.dig(:club, :released)).grep(String).filter_map do |value|
      year, season = value.split("-", 2)
      [Integer(year, exception: false), season&.to_sym]
    end.to_set
    existing = @foreign_club.heat_map_releases.index_by { |release| [release.year, release.season.to_sym] }

    Catches::HeatMapSeasons.years_for(@foreign_club).product(seasons).each do |pair|
      year, season = pair
      if wanted.include?(pair)
        # create_or_find_by!: a second admin releasing the same season at the same moment is not an error.
        @foreign_club.heat_map_releases.create_or_find_by!(year: year, season: season) unless existing.key?(pair)
      else
        existing[pair]&.destroy!
      end
    end
  end

  # The member page's default view: Walleye (tagged included), every released
  # season. The sliders are tuned against the map members will actually get,
  # on every member's catches: few may have joined yet, and an admin tuning
  # the heat should not need them to.
  def load_preview
    @years = Catches::HeatMapSeasons.years_for(@foreign_club)
    @released = @foreign_club.heat_map_released
    member_view = Catches::HeatMapMemberFilters.from_params(
      ActionController::Parameters.new, released: @released, species: Species.all.to_a
    )
    @points = Catches::HeatMapPoints.call(club: @foreign_club, **member_view.to_query, participants_only: false)
  end
end
