class CreateHeatMapReleases < ActiveRecord::Migration[8.0]
  # Which fishing seasons a club's members may see on the heat map. A site
  # admin ticks a year + season pair to release it; until then members get
  # no points from it. Season is the HeatMapRelease enum (spring, summer,
  # fall, ice).
  def change
    create_table :heat_map_releases do |t|
      t.references :club, null: false, foreign_key: true
      t.integer :year, null: false
      t.integer :season, null: false
      t.timestamps
    end
    add_index :heat_map_releases, [:club_id, :year, :season], unique: true
  end
end
