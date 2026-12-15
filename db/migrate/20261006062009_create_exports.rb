# frozen_string_literal: true

# Creates the exports table and the export_status and export_result enums
class CreateExports < ActiveRecord::Migration[8.0]
  def change
    create_enum :export_status, ['pending', 'queued', 'working', 'completed']
    create_enum :export_result, ['ready', 'failed', 'purged']

    create_table :exports do |t|
      t.string     :name, null: false

      t.jsonb      :filter, null: false
      t.boolean    :obfuscate_locations, # rubocop:disable Rails/ThreeStateBooleanColumn -- null is a meaningful third state
        comment: 'null decides from creator permissions at generation time; true always obfuscates'
      t.string     :forced_timezone,
        comment: 'Optional timezone identifier applied to all exported timestamps'

      t.string     :export_type, limit: 16, null: false
      t.jsonb      :export_options, comment: 'Additional options for the export'

      # No database default: AASM sets the initial state so its callbacks run.
      t.column     :status, :export_status, null: false
      t.column     :result, :export_result, comment: 'Outcome of the export, set once status is completed'
      t.text       :error, comment: 'User visible error message if the export failed'

      t.datetime   :started_at
      t.datetime   :finished_at
      t.datetime   :expires_at

      t.integer    :download_count, null: false, default: 0

      t.references :creator, null: false, foreign_key: { to_table: :users }

      t.references :project, null: false, foreign_key: { on_delete: :cascade }

      t.timestamps

      t.check_constraint "(status = 'completed') = (result IS NOT NULL)", name: 'exports_result_set_when_completed'
    end
  end
end
