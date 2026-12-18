# frozen_string_literal: true

require 'aasm/rspec'

describe Export::StateMachine do
  describe 'state machine' do
    let(:export) { create(:export) }
    let(:export_with_file) { create(:export, :with_zip_file) }
    let(:job_class) { BawWorkers::Jobs::Export::ExportJob }
    let(:now) { Time.utc(2026, 7, 29, 3, 50, 44) }

    before { allow(job_class).to receive(:enqueue) }

    it 'starts in the pending state without a result' do
      expect(export).to have_state(:pending)
      expect(export.result).to be_nil
    end

    it 'disallows direct assignment to status' do
      expect { export.status = 'completed' }.to raise_error(AASM::NoDirectAssignmentError)
    end

    it 'does not allow a result unless the export is completed' do
      expect { export.update_column(:result, 'ready') } # rubocop:disable Rails/SkipsModelValidations -- bypassing the model is the point
        .to raise_error(ActiveRecord::StatementInvalid, /exports_result_set_when_completed/)
    end

    describe 'enqueue event' do
      it 'transitions from pending to queued' do
        expect(export).to transition_from(:pending).to(:queued).on_event(:enqueue)
      end

      it 'transitions from completed to queued only when the result is failed or purged' do
        export.result = :ready
        expect(export).not_to transition_from(:completed).to(:queued).on_event(:enqueue)

        export.result = :failed
        expect(export).to transition_from(:completed).to(:queued).on_event(:enqueue)

        export.result = :purged
        expect(export).to transition_from(:completed).to(:queued).on_event(:enqueue)
      end

      it 'does not transition from queued or working' do
        expect(export).not_to transition_from(:queued).to(:queued).on_event(:enqueue)
        expect(export).not_to transition_from(:working).to(:queued).on_event(:enqueue)
      end

      it 'reloads under pessimistic lock before validating the transition' do
        stale_copy = Export.find(export_with_file.id)
        export_with_file.work!
        export_with_file.finish!

        expect { stale_copy.enqueue! }.to raise_error(AASM::InvalidTransition)
        expect(job_class).not_to have_received(:enqueue)
      end
    end

    describe 'work event' do
      it 'transitions from pending, queued, and working to working' do
        expect(export).to transition_from(:pending).to(:working).on_event(:work)
        expect(export).to transition_from(:queued).to(:working).on_event(:work)
        expect(export).to transition_from(:working).to(:working).on_event(:work)
      end

      it 'transitions from completed to working only when the result is failed' do
        export.result = :failed
        expect(export).to transition_from(:completed).to(:working).on_event(:work)

        export.result = :ready
        expect(export).not_to transition_from(:completed).to(:working).on_event(:work)

        export.result = :purged
        expect(export).not_to transition_from(:completed).to(:working).on_event(:work)
      end

      it 'clears the previous failure' do
        export.work!
        export.record_failure!('old error')

        export.work!

        expect(export.reload).to have_attributes(status: 'working', result: nil, error: nil, finished_at: nil)
      end

      context 'when the export asks for unobfuscated locations and the creator does not own the project' do
        before do
          export.update!(obfuscate_locations: false)
          allow(export).to receive(:creator_is_owner?).and_return(false)
        end

        it 'completes the export instead of claiming it' do
          [:pending, :queued, :working].each do |state|
            expect(export).to transition_from(state).to(:completed).on_event(:work)
            expect(export).not_to transition_from(state).to(:working).on_event(:work)
          end

          export.result = :failed
          expect(export).to transition_from(:completed).to(:completed).on_event(:work)
          expect(export).not_to transition_from(:completed).to(:working).on_event(:work)
        end

        it 'records a failed result with the reason, without starting work' do
          Timecop.freeze(now) { export.work! }

          expect(export.reload).to have_attributes(
            status: 'completed',
            result: 'failed',
            error: /Cannot generate an export with obfuscate locations disabled unless you're an owner of this project./,
            started_at: nil,
            finished_at: now
          )
        end
      end

      it 'claims an export asking for unobfuscated locations while the creator owns the project' do
        export.obfuscate_locations = false
        allow(export).to receive(:creator_is_owner?).and_return(true)

        expect(export).to transition_from(:queued).to(:working).on_event(:work)
      end
    end

    describe 'finish event' do
      it 'transitions from working to completed when a file is attached' do
        expect(export_with_file).to transition_from(:working).to(:completed).on_event(:finish)
      end

      it 'does not transition from working when no file is attached' do
        expect(export).not_to transition_from(:working).to(:completed).on_event(:finish)
      end

      it 'does not transition from other states' do
        expect(export_with_file).not_to transition_from(:pending).to(:completed).on_event(:finish)
        expect(export_with_file).not_to transition_from(:queued).to(:completed).on_event(:finish)
        expect(export_with_file).not_to transition_from(:completed).to(:completed).on_event(:finish)
      end

      it 'sets the result to ready, finished_at, and expires_at' do
        Timecop.freeze(now) do
          export_with_file.work!
          export_with_file.finish!

          expect(export_with_file.reload).to have_attributes(
            status: 'completed',
            result: 'ready',
            error: nil,
            finished_at: now,
            expires_at: now + Settings.actions.export.expires_after.seconds
          )
        end
      end
    end

    describe 'record_failure event' do
      it 'transitions from working to completed' do
        expect(export).to transition_from(:working).to(:completed).on_event(:record_failure, 'boom')
      end

      it 'does not transition from other states' do
        expect(export).not_to transition_from(:pending).to(:completed).on_event(:record_failure, 'boom')
        expect(export).not_to transition_from(:queued).to(:completed).on_event(:record_failure, 'boom')
        expect(export).not_to transition_from(:completed).to(:completed).on_event(:record_failure, 'boom')
      end

      it 'sets the result to failed, the error message, and finished_at without swallowing persistence errors' do
        Timecop.freeze(now) do
          export.work!
          export.record_failure!('something broke')

          expect(export.reload).to have_attributes(
            status: 'completed',
            result: 'failed',
            error: 'something broke',
            finished_at: now
          )
        end

        export.work!
        allow(export).to receive(:save).and_raise(ActiveRecord::ActiveRecordError, 'db down')
        expect { export.record_failure!('another failure') }.to raise_error(ActiveRecord::ActiveRecordError, 'db down')
      end
    end

    describe 'purge event' do
      it 'allows purging only a completed export whose result is ready' do
        export.result = :ready
        expect(export).to transition_from(:completed).to(:completed).on_event(:purge)

        export.result = :failed
        expect(export).not_to transition_from(:completed).to(:completed).on_event(:purge)

        export.result = :purged
        expect(export).not_to transition_from(:completed).to(:completed).on_event(:purge)
      end

      it 'does not allow purging from other states' do
        expect(export).not_to transition_from(:pending).to(:pending).on_event(:purge)
        expect(export).not_to transition_from(:queued).to(:queued).on_event(:purge)
        expect(export).not_to transition_from(:working).to(:working).on_event(:purge)
      end

      it 'sets the result to purged and preserves finished_at and expires_at' do
        ready_export = Timecop.freeze(now) { create(:export, :ready_with_zip_file) }

        Timecop.freeze(now + 1.hour) { ready_export.purge! }

        expect(ready_export.reload).to have_attributes(
          status: 'completed',
          result: 'purged',
          finished_at: now,
          expires_at: now + Settings.actions.export.expires_after.seconds,
          file: be_blank
        )
      end
    end
  end
end
