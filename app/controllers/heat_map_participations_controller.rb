# A member joining the club heat map, or opting out of it. Joining adds their
# catches to the map and gives them access to it; opting out takes both away,
# and from then on only a site admin can change it back (the member edit page
# in the admin area). Both are available only while the club's heat map is on.
class HeatMapParticipationsController < ApplicationController
  before_action :require_sign_in!
  before_action :require_heat_map_enabled!

  def create
    if current_membership.heat_map_opted_out?
      redirect_to heat_map_catches_path, alert: "Only a site admin can let you back into the heat map."
    else
      current_membership.update!(heat_map_participation: :joined)
      redirect_to heat_map_catches_path, notice: "You've joined the heat map."
    end
  end

  def destroy
    if current_membership.heat_map_joined?
      current_membership.update!(heat_map_participation: :opted_out)
      redirect_to heat_map_catches_path,
                  notice: "You've opted out of the heat map. Only a site admin can let you back in."
    else
      redirect_to heat_map_catches_path
    end
  end

  private

  def require_heat_map_enabled!
    head :not_found unless current_club&.heat_map_enabled?
  end
end
