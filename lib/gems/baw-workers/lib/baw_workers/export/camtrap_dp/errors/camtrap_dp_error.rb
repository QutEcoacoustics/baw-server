# frozen_string_literal: true

module BawWorkers
  module Export
    module CamtrapDp
      module Errors
        # Base class for Camtrap DP export errors.
        class CamtrapDpError < StandardError; end

        class InputError < CamtrapDpError; end
        class NoDataError < InputError; end

        # Errors during package generation and validation; these are not user errors.
        class ValidationError < CamtrapDpError; end

        class ProjectLicenseError < ValidationError; end
        class PackageLoadError < ValidationError; end
        class DescriptorValidationError < ValidationError; end
        class CsvValidationError < ValidationError; end
      end
    end
  end
end
