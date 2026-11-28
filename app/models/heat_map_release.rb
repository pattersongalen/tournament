# One released fishing season of a club's heat map: members can see the
# catches inside it once a site admin has released it. See
# Catches::HeatMapSeasons for what the dates of each season are.
class HeatMapRelease < ApplicationRecord
  belongs_to :club

  enum :season, { spring: 0, summer: 1, fall: 2, ice: 3 }

  validates :year, numericality: { only_integer: true, in: 2000..2100 }
  validates :season, presence: true, uniqueness: { scope: [:club_id, :year] }
end
