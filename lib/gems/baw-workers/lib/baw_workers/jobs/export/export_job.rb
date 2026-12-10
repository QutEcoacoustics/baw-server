# frozen_string_literal: true

module BawWorkers
  module Jobs
    module Export
      # Generates an export's file in the background.
      class ExportJob < BawWorkers::Jobs::ApplicationJob
        queue_as Settings.actions.export.queue

        perform_expects ::Export

        # Repeats ApplicationJob's retry_on, which its discard_on(StandardError) currently overrides.
        # Remove once https://github.com/QutEcoacoustics/baw-server/issues/1086 is fixed.
        retry_on ::ActiveRecord::DatabaseConnectionError, PG::ConnectionBad, Redis::CannotConnectError, wait: 1.minute,
          attempts: 3

        # @param export [::Export]
        def self.enqueue(export)
          perform_later!(export)
        end

        def perform(export)
          export.generate!
        end

        def create_job_id
          ::BawWorkers::ActiveJob::Identity::Generators.generate_keyed_id(self, { id: arguments.first&.id })
        end

        def name
          job_id
        end
      end
    end
  end
end
