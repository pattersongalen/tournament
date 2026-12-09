class CreateOfflineNavigationEvents < ActiveRecord::Migration[8.1]
  def change
    create_table :offline_navigation_events do |t|
      t.uuid :event_id, null: false, index: { unique: true }
      t.string :reason, null: false, limit: 32
      t.string :route, null: false, limit: 32
      t.string :app_build, null: false, limit: 80
      t.datetime :occurred_at, null: false, index: true
      t.integer :elapsed_ms, null: false
      t.integer :deadline_ms, null: false
      t.datetime :received_at, null: false, index: true
    end
  end
end
