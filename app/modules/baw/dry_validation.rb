# frozen_string_literal: true

module Baw
  # Extensions for dry-validation.
  module DryValidation
    # Included into Dry::Validation::Result by Baw::Patch.apply.
    module ResultExtensions
      # Adds each error message to `errors`, keyed by the full dotted path from `attribute`.
      # e.g. an error at [:contributors, 0, :title] for :export_options is added to
      # `export_options.contributors.0.title`. Errors without a path are added to `attribute`.
      # @param errors [ActiveModel::Errors]
      # @param attribute [Symbol, String] the attribute that was validated
      # @return [void]
      def to_rails_errors(errors, attribute)
        self.errors.each do |error|
          errors.add([attribute, *error.path].compact.join('.').to_sym, error.text)
        end
      end
    end
  end
end
