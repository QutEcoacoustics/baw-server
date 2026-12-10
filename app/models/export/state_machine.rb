# frozen_string_literal: true

class Export
  # State machine for the `status` column of `Export`. It tracks generation of the export file.
  #
  # Lifecycle:
  #
  #   :pending → :queued → :working → :completed
  #
  # When :completed, a `result` is set:
  #
  # - `ready`: the file can be downloaded until `expires_at`
  # - `failed`: generation failed, and `error` has a user-visible message
  # - `purged`: the file was removed
  #
  # Additional transitions:
  #
  # enqueue:
  #   :completed → :queued, to regenerate an export whose result is `failed` or `purged`.
  #
  # work:
  #   :pending → :working, to generate the export inline without a job.
  #   :working → :working
  #   :completed → :working, if result is `failed`.
  #   :pending/:queued/:working/:completed → :completed, recording a `failed` result instead of starting work,
  #   if `obfuscate_locations` is false and the creator is no longer a project owner.
  #
  # purge:
  #   :completed → :completed, deleting the file of a `ready` export and changing its result to `purged`.
  #   Not called automatically yet; run it manually.
  #
  module StateMachine
    extend ActiveSupport::Concern

    included do
      include AASM

      # @!method result_ready?
      #   @return [Boolean] true if the export completed and its file can be downloaded until `expires_at`
      # @!method result_failed?
      #   @return [Boolean] true if the export completed without a file. `error` has a user-visible message.
      # @!method result_purged?
      #   @return [Boolean] true if the export completed and its file was removed since
      enum :result, { ready: 'ready', failed: 'failed', purged: 'purged' }, prefix: :result

      aasm column: :status, no_direct_assignment: true, whiny_persistence: true, requires_lock: true do
        # @!method pending?
        #   @return [Boolean] true if the export has not been queued
        state :pending, initial: true
        # @!method queued?
        #   @return [Boolean] true if a job has been enqueued to generate the export
        state :queued
        # @!method working?
        #   @return [Boolean] true if the export is being generated
        state :working
        # @!method completed?
        #   @return [Boolean] true if generation has finished. `result` says how it finished.
        state :completed

        # @!method enqueue!
        #   Enqueue a job to generate the export. A completed export whose result is failed or purged
        #   can be enqueued again to regenerate it.
        #   The job is enqueued inside the locked transaction, so `queued` is rolled back if the job is rejected.
        #   @raise [AASM::InvalidTransition] if the export is not pending, failed, or purged
        #   @raise [BawWorkers::ActiveJob::EnqueueError] if the job is not accepted
        #   @return [Boolean]
        # @!method may_enqueue?
        #   @return [Boolean]
        event :enqueue, success: :enqueue_export_job do
          transitions from: :pending, to: :queued
          transitions from: :completed, to: :queued, guard: :regenerable?, after: :clear_result
        end

        # @!method work!
        #   Claim the export for generation. Generation always starts from scratch.
        #
        #   - `:pending` can be claimed to generate an export inline, without a job.
        #   - `:working` can be reclaimed. ExportJob ids are keyed by export id and a job id cannot be enqueued
        #     again while it is queued or running, so a job that finds the export `:working` is looking at an
        #     attempt that did not finish: a retry after a database connection error, or a job re-run after its
        #     worker died.
        #   - `:completed` with a failed result can be claimed by a job retry after the previous attempt
        #     recorded its failure.
        #
        #   The export goes to `:completed` with a failed result instead of `:working` when it asks for
        #   unobfuscated locations and the creator no longer owns the project. See
        #   {#unobfuscated_locations_forbidden?}. The return value only says that a transition happened, so
        #   check `working?` afterwards to know whether to generate.
        #   @raise [AASM::InvalidTransition] if the export is completed with a ready or purged result
        #   @return [Boolean]
        # @!method may_work?
        #   @return [Boolean]
        event :work do
          # AASM takes the first transition whose guards pass, so the refusal must come before the claims below.
          transitions(
            from: [:pending, :queued, :working],
            to: :completed,
            guard: :unobfuscated_locations_forbidden?,
            after: :record_unobfuscated_locations_failure
          )
          transitions(
            from: :completed,
            to: :completed,
            guards: [:result_failed?, :unobfuscated_locations_forbidden?],
            after: :record_unobfuscated_locations_failure
          )

          transitions from: [:pending, :queued, :working], to: :working, after: :prepare_for_work
          transitions from: :completed, to: :working, guard: :result_failed?, after: :prepare_for_work
        end

        # @!method finish!
        #   Complete the export with a ready result once the generated file is attached.
        #   @raise [AASM::InvalidTransition] if the export is not working or has no file attached
        #   @return [Boolean]
        # @!method may_finish?
        #   @return [Boolean]
        event :finish do
          transitions from: :working, to: :completed, guard: :file_attached?, after: :mark_ready
        end

        # @!method record_failure!(message = nil)
        #   Complete the export with a failed result.
        #   @param message [String, nil] user-visible error message
        #   @raise [AASM::InvalidTransition] if the export is not working
        #   @return [Boolean]
        # @!method may_record_failure?
        #   @return [Boolean]
        event :record_failure do
          transitions from: :working, to: :completed, after: :mark_failed
        end

        # @!method purge!
        #   Remove the file of a ready export and change its result to purged.
        #   @raise [AASM::InvalidTransition] if the export is not completed with a ready result
        #   @return [Boolean]
        # @!method may_purge?
        #   @return [Boolean]
        event :purge, success: :purge_attached_file do
          transitions from: :completed, to: :completed, guard: :result_ready?, after: :mark_purged
        end
      end
    end

    private

    #
    # state machine guards
    #

    def regenerable?
      result_failed? || result_purged?
    end

    def file_attached?
      file.attached?
    end

    # Whether the export asks for unobfuscated locations but its creator no longer owns the project.
    #
    # Only an owner may export exact site locations. The validation `validate_obfuscate_locations` checks this
    # when the export is created, but only on create: when it ran on every save, any later status change on an
    # export whose creator had lost ownership raised RecordInvalid (commit a686d8b0). The creator can lose
    # ownership after creation, while the job is queued, before a retry, or before a failed export is
    # regenerated. So the rule is checked again here, inside the locked transition, before any work starts.
    # Downloads check it a third time, in `creator_can_download?`.
    def unobfuscated_locations_forbidden?
      obfuscate_locations == false && !creator_is_owner?
    end

    #
    # state machine callbacks
    #

    def enqueue_export_job
      BawWorkers::Jobs::Export::ExportJob.enqueue(self)
    end

    def clear_result
      self.result = nil
      self.error = nil
      self.finished_at = nil
      self.expires_at = nil
    end

    def prepare_for_work
      clear_result

      # Persist the resolved value so later download checks see what the generated file actually contains.
      self.obfuscate_locations = !creator_is_owner? if obfuscate_locations.nil?

      self.started_at = Time.current
    end

    def mark_ready
      self.result = :ready
      self.finished_at = Time.current
      self.expires_at = finished_at + Settings.actions.export.expires_after.seconds
    end

    def mark_failed(message = nil)
      self.result = :failed
      self.error = message
      self.finished_at = Time.current
    end

    # Completes the export with a failed result that tells the user why it was not generated.
    # The failure is permanent for this export, so it is not retried and admins are not emailed.
    def record_unobfuscated_locations_failure
      mark_failed("Cannot generate an export with obfuscate locations disabled unless you're an owner of this project.")
    end

    def mark_purged
      self.result = :purged
    end

    def purge_attached_file
      file.purge if file.attached?
    end
  end
end
