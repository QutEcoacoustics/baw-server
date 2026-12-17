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
require 'rails_helper'

describe Export do
  subject(:export) { build(:export, :with_zip_file, filter: filter) }

  let(:filter) { {} }

  it { is_expected.to be_valid }
  it { is_expected.to belong_to(:creator) }
  it { is_expected.to belong_to(:project) }
  it { is_expected.to have_attributes(status: 'pending', download_count: 0) }
  it { is_expected.to validate_length_of(:name).is_at_least(2).is_at_most(255) }
  it { is_expected.to validate_presence_of(:export_type) }
  it { is_expected.to validate_numericality_of(:download_count).only_integer.is_greater_than_or_equal_to(0) }

  describe 'scopes' do
    let(:creator) { create(:user) }
    let(:project) { create(:project, creator:) }

    let!(:small_expired_export) {
      create(:export, :with_zip_file, creator:, project:, expires_at: 1.day.ago)
        .tap { |e| e.file.blob.update!(byte_size: 10) }
    }
    let!(:large_unexpired_export) {
      create(:export, :with_zip_file, creator:, project:, expires_at: 1.day.from_now)
        .tap { |e| e.file.blob.update!(byte_size: 30) }
    }

    it 'largest_first orders exports from the largest file to the smallest' do
      expect(Export.largest_first).to eq([large_unexpired_export, small_expired_export])
    end

    it 'larger_than returns only exports with a file larger than the given number of bytes' do
      expect(Export.larger_than(20)).to eq([large_unexpired_export])
    end

    it 'expired returns only exports whose expires_at is in the past' do
      expect(Export.expired).to eq([small_expired_export])
    end
  end

  describe '#validate' do
    let(:errors) { export.tap(&:validate).errors }

    it 'adds an error to file when the attached file does not have the zip content type' do
      export.file.blob.content_type = 'application/none'

      expect(errors[:file]).to eq(['must be a zip file'])
    end

    it 'adds an error to export_options when a camtrap_dp option has a value that is not allowed' do
      export.export_options = { project_capture_method: ['invalid'] }

      expect(errors[:export_options]).to include(
        'project_capture_method.0 must be one of: activityDetection, continuous, recordingSchedule'
      )
    end

    context 'when obfuscate_locations is false' do
      before { export.obfuscate_locations = false }

      it 'is not valid if the creator is not the project owner' do
        expect(errors[:obfuscate_locations]).to eq(['can only be set to false by the project owner'])
      end
    end

    context 'when forced_timezone is invalid' do
      before { export.forced_timezone = 'invalid' }

      it 'is not valid' do
        expect(errors[:forced_timezone]).to eq(['is not a valid timezone'])
      end
    end

    ['Australia/Brisbane', nil, ''].each do |tz|
      context "when forced_timezone is #{tz.inspect}" do
        before { export.forced_timezone = tz }

        it 'is valid' do
          expect(export).to be_valid
        end
      end
    end

    context 'when filter is nil' do
      let(:filter) { nil }

      it 'is not valid' do
        expect(errors[:filter]).to include('cannot be nil')
      end
    end

    context 'when filter contains outer keys' do
      let(:filter) { { filter: {} } }

      it 'is not valid' do
        expect(errors[:filter]).to include(
            'must be an inner filter, cannot contain any of filter, projection, paging, sorting'
          )
      end
    end

    context 'with invalid filter syntax' do
      let(:filter) { { invalid: true } }

      it 'is not valid' do
        expect(errors[:filter]).to include(
          'Filter parameters were not valid: Unrecognized combiner or field name `invalid`.'
        )
      end
    end
  end

  describe '#build_generator' do
    it 'returns a generator that responds to call and filter_as_relation for every export type' do
      Export.export_types.each_key do |type|
        generator = build(:export, export_type: type).send(:build_generator)

        expect(generator).to respond_to(:call, :filter_as_relation)
      end
    end
  end

  describe '#download_token' do
    let(:export) { create(:export) }

    it 'creates a signed token that identifies the export for download' do
      expect(Export.find_download_token!(export.download_token)).to eq(export)
    end
  end

  describe '#generate!' do
    create_entire_hierarchy

    let(:forced_timezone) { nil }

    let(:export) {
      create(:export, creator: owner_user, project:, export_options: options, filter: filter,
        forced_timezone: forced_timezone)
    }

    let(:exporter) { BawWorkers::Export::CamtrapDp::Exporter }

    let(:options) {
      {
        contributors: [{ title: 'Alice', path: 'http://www.test' }],
        project_capture_method: ['continuous', 'recordingSchedule'],
        project_sampling_design: 'systematicRandom',
        emit_project_license: true
      }
    }

    let(:now) { Time.utc(2026, 7, 29, 3, 50, 44) }

    around { |example| Timecop.freeze(now) { example.run } }

    after { clear_pending_jobs }

    context 'when successful' do
      it 'enqueues one completed export email when the export becomes ready' do
        export.generate!

        expect_enqueued_jobs(1, of_class: ActionMailer::MailDeliveryJob)
      end

      it 'marks the export ready with a zip file attached' do
        export.generate!

        expect(export).to have_attributes(
          status: 'completed', result: 'ready', error: nil, started_at: now, finished_at: now, expires_at: now + 7.days,
          file: have_attributes(content_type: 'application/zip', filename: have_attributes(extension: 'zip'))
        )
      end
    end

    [
      ['Australia/Darwin', '+09:30'],
      [nil, '+10:00'],
      ['', '+10:00']
    ].each do |tz, offset|
      context "when forced_timezone is #{tz.inspect}" do
        let(:forced_timezone) { tz }

        before { site.update!(tzinfo_tz: 'Australia/Brisbane') }

        it "writes ZIP CSV timestamps with the #{offset} offset" do
          export.generate!

          expected_start = audio_recording.recorded_date.getlocal(offset)

          Zip::File.open_buffer(export.file.download) do |zip|
            deployment = CSV.parse(zip.read('deployments.csv'), headers: true).first
            media = CSV.parse(zip.read('media.csv'), headers: true).first
            observation = CSV.parse(zip.read('observations.csv'), headers: true).first

            expect(deployment['deploymentStart']).to eq(expected_start.iso8601(0))
            expect(media['timestamp']).to eq(expected_start.iso8601(6))
            expect(observation['eventStart'])
              .to eq((expected_start + audio_event.start_time_seconds.seconds).iso8601(6))
          end
        end
      end
    end

    context 'when the completed email cannot be enqueued' do
      it 'leaves the export completed with a ready result' do
        allow(ExportMailer).to receive(:completed_export_message).and_raise(Redis::CannotConnectError, 'redis down')

        export.generate!

        expect(export.reload).to have_attributes(status: 'completed', result: 'ready', error: nil, file: be_attached)
      end
    end

    context 'when filtering conditions span multiple projects' do
      let(:other_project) { create(:project, creator: owner_user) }
      let(:other_site) { create(:site_with_lat_long, creator: owner_user, projects: [other_project], region: nil) }
      let(:other_recording) { create(:audio_recording, site: other_site, creator: owner_user, uploader: owner_user) }
      let(:filter) { { audio_recording_id: { in: [audio_recording.id, other_recording.id] } } }

      let(:exported_observations) {
        zip = Zip::File.open_buffer(export.file.download)
        csv = zip.read('observations.csv')
        CSV.parse(csv, headers: true).pluck('observationID')
      }

      before do
        other_event = create(:audio_event, audio_recording: other_recording, creator: owner_user)
        create(:tagging, audio_event: other_event, tag: tag, creator: owner_user)
      end

      it 'only exports audio events from the project scope' do
        export.generate!

        # The creator owns both projects, so the other project's audio event would be
        # exported, if exports were not correctly project scoped.
        expect(exported_observations).not_to be_empty
        expect(exported_observations).to all(end_with("/audio_events/#{audio_event.id}"))
      end
    end

    context 'when the exporter raises a Camtrap DP InputError' do
      it 'records the failure without raising' do
        allow(exporter).to receive(:new).and_raise(BawWorkers::Export::CamtrapDp::Errors::NoDataError, 'no data')

        expect { export.generate! }.not_to raise_error
        expect(export.reload).to have_attributes(
          status: 'completed', result: 'failed', error: 'no data', finished_at: now
        )
      end

      it 'does not enqueue the completed export email' do
        allow(exporter).to receive(:new).and_raise(BawWorkers::Export::CamtrapDp::Errors::NoDataError, 'no data')

        export.generate!

        expect_enqueued_jobs(0, of_class: ActionMailer::MailDeliveryJob)
      end
    end

    context 'when the exporter raises a Camtrap DP ValidationError' do
      it 'records a generic failure and re-raises' do
        allow(exporter).to receive(:new).and_raise(BawWorkers::Export::CamtrapDp::Errors::ValidationError, 'bad data')

        expect { export.generate! }.to raise_error(BawWorkers::Export::CamtrapDp::Errors::ValidationError, 'bad data')
        expect(export.reload).to have_attributes(
          status: 'completed', result: 'failed', error: 'An unexpected error occurred while generating the export.'
        )
      end
    end

    context 'when the exporter raises an unexpected error' do
      it 'records a generic failure and re-raises' do
        allow(exporter).to receive(:new).and_raise(StandardError, 'secret detail')

        expect { export.generate! }.to raise_error(StandardError, 'secret detail')
        expect(export.reload).to have_attributes(
          status: 'completed', result: 'failed', error: 'An unexpected error occurred while generating the export.'
        )
      end
    end

    context 'when saving the failure also raises a database error' do
      it 'raises the original error' do
        allow(exporter).to receive(:new).and_raise(StandardError, 'original')
        allow(export).to receive(:record_failure!).and_raise(ActiveRecord::ActiveRecordError, 'db down')

        expect { export.generate! }.to raise_error(StandardError, 'original')
      end
    end

    context 'when the export produces no file' do
      it 'raises an error and records the export as failed' do
        allow(exporter).to receive(:new).and_return(instance_double(exporter, call: nil))

        expect { export.generate! }.to raise_error(AASM::InvalidTransition, /file_attached\?/)
        expect(export.reload).to have_attributes(status: 'completed', result: 'failed', file: be_blank)
      end
    end

    context 'when obfuscate_locations is false and the creator is no longer a project owner' do
      let(:export) {
        create(:export, creator: owner_user, project:, export_options: options, filter:, obfuscate_locations: false)
      }

      before do
        export
        owner_permission.update!(level: 'writer')
      end

      it 'records the failure with a specific message without raising' do
        expect { export.generate! }.not_to raise_error
        expect(export.reload).to have_attributes(
          status: 'completed',
          result: 'failed',
          error: /Cannot generate an export with obfuscate locations disabled unless you're an owner of this project/,
          started_at: nil,
          file: be_blank
        )
      end
    end

    context 'when obfuscate_locations is nil' do
      let(:export) {
        create(:export, creator: owner_user, project:, export_options: options, filter:, obfuscate_locations: nil)
      }

      it 'saves false when the creator is a project owner' do
        export.generate!

        expect(export.reload).to have_attributes(result: 'ready', obfuscate_locations: false)
      end

      it 'saves true when the creator is not a project owner' do
        owner_permission.update!(level: 'writer')

        export.generate!

        expect(export.reload).to have_attributes(result: 'ready', obfuscate_locations: true)
      end

      it 'stops allowing the download when the creator is no longer an owner' do
        export.generate!
        owner_permission.update!(level: 'reader')

        expect(export.reload.creator_can_download?).to be false
      end
    end

    context 'when the export is already ready' do
      it 'returns without generating and leaves the export unchanged' do
        export.generate!
        export.update!(finished_at: 1.day.ago)

        expect { export.generate! }.not_to(change { export.reload.attributes })
        expect(export).to have_attributes(status: 'completed', result: 'ready', file: be_attached)
      end
    end

    context 'when the export has a failed result' do
      it 'clears the previous error and generates the export' do
        Timecop.freeze(now - 1.hour) do
          export.work!
          export.record_failure!('old error')
        end

        export.generate!

        expect(export.reload).to have_attributes(
          status: 'completed', result: 'ready', error: nil, started_at: now, finished_at: now
        )
      end
    end
  end

  describe '#enqueue!' do
    let(:export) { create(:export) }

    let(:job_class) { BawWorkers::Jobs::Export::ExportJob }

    before { allow(job_class).to receive(:enqueue) }

    it 'marks the export queued and enqueues the job' do
      export.enqueue!

      expect(export.reload.status).to eq('queued')
      expect(job_class).to have_received(:enqueue).with(export)
    end

    it 're-enqueues a failed export and clears the previous failure' do
      export.work!
      export.record_failure!('old error')

      export.enqueue!

      expect(export.reload).to have_attributes(status: 'queued', result: nil, error: nil, finished_at: nil)
    end

    it 'raises an error and does not enqueue a job for a ready export' do
      export = create(:export, :ready_with_zip_file)

      expect { export.enqueue! }.to raise_error(AASM::InvalidTransition, /cannot transition from 'completed'/)
      expect(export.reload).to have_attributes(status: 'completed', result: 'ready')
      expect(job_class).not_to have_received(:enqueue)
    end

    it 'leaves the export unchanged when the job fails to enqueue' do
      allow(job_class).to receive(:enqueue).and_raise(BawWorkers::ActiveJob::EnqueueError)

      expect { export.enqueue! }.to raise_error(BawWorkers::ActiveJob::EnqueueError)
      expect(export.reload.status).to eq('pending')
    end

    it 're-enqueues a purged export and clears its previous result' do
      export = create(:export, :ready_with_zip_file)
      export.purge!

      export.enqueue!

      expect(export.reload).to have_attributes(status: 'queued', result: nil, finished_at: nil, expires_at: nil)
    end
  end

  describe '#purge!' do
    let(:export) { create(:export, :ready_with_zip_file) }

    it 'removes the file and changes the result to purged' do
      export.purge!

      expect(export.reload).to have_attributes(status: 'completed', result: 'purged', file: be_blank)
    end

    it 'refuses to purge an export that was already purged' do
      export.purge!

      expect { export.purge! }.to raise_error(AASM::InvalidTransition)
      expect(export.reload).to have_attributes(status: 'completed', result: 'purged')
    end

    it 'purges an export with obfuscate_locations false whose creator is not a project owner' do
      export.update!(obfuscate_locations: false)

      export.purge!

      expect(export.reload).to have_attributes(result: 'purged', file: be_blank)
    end

    {
      queued: :enqueue!,
      working: :work!
    }.each do |status, event|
      it "refuses to purge an export that another process has moved to #{status}" do
        allow(BawWorkers::Jobs::Export::ExportJob).to receive(:enqueue)
        export = create(:export, :with_zip_file)

        # still thinks it is pending
        stale_export = Export.find(export.id)

        export.public_send(event)

        expect { stale_export.purge! }.to raise_error(
          AASM::InvalidTransition, /Event 'purge' cannot transition from '#{status}'\./
        )
        expect(export.reload).to have_attributes(result: nil, file: be_attached)
      end
    end
  end
end
