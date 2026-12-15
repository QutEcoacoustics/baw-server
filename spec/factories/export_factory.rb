# frozen_string_literal: true

# == Schema Information
#
# Table name: exports
#
#  id                                                                                                    :bigint           not null, primary key
#  download_count                                                                                        :integer          default(0), not null
#  error(User visible error message if the export failed)                                                :text
#  expires_at                                                                                            :datetime
#  export_type                                                                                           :string(16)       not null
#  filter                                                                                                :jsonb            not null
#  finished_at                                                                                           :datetime
#  forced_timezone(Optional timezone identifier applied to all exported timestamps)                      :string
#  name                                                                                                  :string           not null
#  obfuscate_locations(null decides from creator permissions at generation time; true always obfuscates) :boolean
#  export_options(Additional options for the export)                                                     :jsonb
#  result(Outcome of the export, set once status is completed)                                           :enum
#  started_at                                                                                            :datetime
#  status                                                                                                :enum             not null
#  created_at                                                                                            :datetime         not null
#  updated_at                                                                                            :datetime         not null
#  creator_id                                                                                            :bigint           not null
#  project_id                                                                                            :bigint           not null
#
# Indexes
#
#  index_exports_on_creator_id  (creator_id)
#  index_exports_on_project_id  (project_id)
#
# Foreign Keys
#
#  fk_rails_...  (creator_id => users.id)
#  fk_rails_...  (project_id => projects.id) ON DELETE => cascade
#
FactoryBot.define do
  factory :export do
    sequence(:name) { |n| "export_#{n}" }

    obfuscate_locations { true }
    forced_timezone { nil }
    export_type { 'camtrap_dp' }

    filter { {} }
    export_options do
      {
        contributors: [{ title: 'Alice' }],
        project_capture_method: ['continuous'],
        project_sampling_design: 'systematicRandom'
      }
    end

    # Handled by state machine
    # status { 'pending' }

    started_at { nil }
    finished_at { nil }
    expires_at { nil }

    error { nil }

    download_count { 0 }

    created_at { nil }
    updated_at { nil }

    creator
    project

    trait :camtrap_dp do
      export_type { 'camtrap_dp' }
    end

    trait :with_zip_file do
      after(:build) do |export|
        file = Rack::Test::UploadedFile.new(Fixtures.zip_fixture, 'application/zip')
        export.file.attach(file)
      end
    end

    trait :ready_with_zip_file do
      with_zip_file

      after(:create) do |export|
        export.work!
        export.finish!
      end
    end
  end
end
