class AddHeatMapParticipationToClubMemberships < ActiveRecord::Migration[8.0]
  # Whether a member takes part in the club heat map: only joined members'
  # catches are on it, and only joined members can open it (site admins see
  # all of it regardless). Everyone starts not_joined. A member can join and
  # can opt out, but once opted_out only a site admin can change it back.
  # Values are the ClubMembership enum: not_joined 0, joined 1, opted_out 2.
  def change
    add_column :club_memberships, :heat_map_participation, :integer, null: false, default: 0
  end
end
