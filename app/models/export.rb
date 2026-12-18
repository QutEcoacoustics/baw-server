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
class Export < ApplicationRecord
  include StateMachine
  extend Schema

  belongs_to :creator, class_name: 'User', inverse_of: :created_exports
  belongs_to :project, inverse_of: :exports

  has_one_attached :file

  EXPORT_TYPE_CAMTRAP_DP = 'camtrap_dp'
  DOWNLOAD_TOKEN_PURPOSE = :export_download

  EXPORT_TYPE_ENUM = {
    EXPORT_TYPE_CAMTRAP_DP => EXPORT_TYPE_CAMTRAP_DP
  }.freeze

  # The classes that implement each export type. Every export type must have an entry.
  # - generator: builds the package; see the interface documented on CamtrapDpGenerator
  # - options_contract: validates `export_options` on create
  # - options_schema: the OpenAPI schema of `export_options`
  EXPORT_TYPE_IMPLEMENTATIONS = {
    EXPORT_TYPE_CAMTRAP_DP => {
      generator: CamtrapDpGenerator,
      options_contract: CamtrapDpOptionsContract,
      options_schema: CamtrapDpOptionsSchema
    }.freeze
  }.freeze

  enum :export_type, EXPORT_TYPE_ENUM, prefix: :export_type, validate: true

  validate :attachment_acceptable, if: -> { file.attached? }
  validate :validate_export_options, on: :create
  validate :validate_obfuscate_locations, on: :create, if: -> { obfuscate_locations == false }
  validate :validate_forced_timezone, if: -> { forced_timezone.present? }

  validates :name, length: { minimum: 2, maximum: 255 }
  validates :export_type, presence: true
  validates :download_count, numericality: { only_integer: true, greater_than_or_equal_to: 0 }

  validate :filter_hash_is_valid, on: :create
  validates :started_at, :finished_at,
    allow_blank: true,
    timeliness: { on_or_before: -> { Time.zone.now }, type: :datetime }

  # Scope to order exports by file size in descending order (largest first).
  scope :largest_first, lambda {
    joins(:file_blob).order(ActiveStorage::Blob.arel_table[:byte_size].desc)
  }

  # Scope to filter exports by file size greater than the given number of bytes.
  scope :larger_than, lambda { |bytes|
    joins(:file_blob).where(ActiveStorage::Blob.arel_table[:byte_size].gt(bytes))
  }

  # Scope to exports whose expires_at is in the past.
  scope :expired, -> { where(arel_table[:expires_at].lt(Time.zone.now)) }

  # Raised by a generator for permanent, safe-to-show errors.
  class UserFacingError < StandardError; end

  # Run the generator for the export, handling file attachment and state transitions.
  #
  # @return [void]
  def generate!
    return unless claim_for_generation!

    build_generator.call do |io, filename, content_type|
      file.attach(io:, filename:, content_type:)
    end

    finish!
    send_completed_email
  rescue UserFacingError => e
    record_failure!(e.message)
  rescue StandardError
    # For any unexpected errors, record a user-facing generic message, then re-raise.
    # For a background job, re-raise is handled by ApplicationJob's `discard_on(StandardError)`,
    # which logs the real error and mails an error notification.
    record_unexpected_failure
    raise
  end

  # Whether the creator's *current* permissions still allow the export to be downloaded.
  # Permissions can be revoked after an export is created, so this is re-checked at download.
  # - the creator must still be a reader (or higher) of the project
  # - an export with unobfuscated locations also requires the creator to still be an owner
  # @return [Boolean]
  def creator_can_download?
    return false if project.blank?

    return true if creator_is_owner?
    return false if obfuscate_locations == false

    Access::Core.can_any?(creator, Access::Permission::READER, project)
  end

  def download_token
    signed_id(purpose: DOWNLOAD_TOKEN_PURPOSE)
  end

  def self.find_download_token!(token)
    find_signed!(token, purpose: DOWNLOAD_TOKEN_PURPOSE)
  end

  def self.filter_settings
    fields = [
      :id, :download_count, :error, :expires_at, :export_type, :filter,
      :finished_at, :forced_timezone, :name, :obfuscate_locations, :export_options, :result, :started_at,
      :status, :created_at, :updated_at, :creator_id, :project_id
    ]

    {
      valid_fields: fields,
      render_fields: fields,
      text_fields: [],
      new_spec_fields: lambda { |_user|
        {
          export_type: nil,
          name: nil,
          obfuscate_locations: nil,
          forced_timezone: nil,
          project_id: nil,
          filter: nil,
          export_options: nil
        }
      },
      controller: :exports,
      action: :filter,
      defaults: {
        order_by: :created_at,
        direction: :desc
      }
    }
  end

  private

  # A failure to enqueue the email must not mark an export that is already ready as failed.
  def send_completed_email
    ExportMailer.completed_export_message(self).deliver_later
  rescue StandardError => e
    logger.error('Failed to enqueue the completed export email', e)
  end

  # `work` either moves the export to `working`, or completes it with a failed result if the creator
  # no longer has permission to export unobfuscated locations.
  #
  # @return [Boolean] true if the export is now `working`; false if `work` recorded a failure, or if the
  #   export already has a ready or purged result.
  def claim_for_generation!
    work!
    working?
  rescue AASM::InvalidTransition
    false
  end

  # Records a generic failure message without masking the caller's original exception if it cannot be
  # recorded: the database may be unavailable, or the export may not have reached `working`.
  def record_unexpected_failure
    record_failure!('An unexpected error occurred while generating the export.')
  rescue ActiveRecord::ActiveRecordError, PG::Error, AASM::InvalidTransition => e
    logger.error('Failed to record export failure', e)
  end

  def export_type_implementation
    EXPORT_TYPE_IMPLEMENTATIONS.fetch(export_type) { raise "Unsupported export type: #{export_type}" }
  end

  def build_generator
    export_type_implementation[:generator].new(self)
  end

  def validate_export_options
    # An invalid export_type will be reported by the enum's validation.
    return unless EXPORT_TYPE_IMPLEMENTATIONS.key?(export_type)

    result = export_type_implementation[:options_contract].new.call(export_options || {})
    return if result.success?

    result.errors.each do |error|
      errors.add(:export_options, "#{error.path.join('.')} #{error.text}")
    end
  end

  def attachment_acceptable
    return if file.content_type == 'application/zip'

    errors.add(:file, 'must be a zip file')
  end

  def validate_obfuscate_locations
    return if project.present? && creator_is_owner?

    errors.add(:obfuscate_locations, 'can only be set to false by the project owner')
  end

  def validate_forced_timezone
    return if ActiveSupport::TimeZone[forced_timezone]

    errors.add(:forced_timezone, 'is not a valid timezone')
  end

  def creator_is_owner?
    Access::Core.can_any?(creator, Access::Permission::OWNER, project)
  end

  def filter_hash_is_valid
    return errors.add(:filter, 'cannot be nil') if filter.nil?
    return errors.add(:filter, 'must be a hash') unless filter.is_a?(Hash)

    outer_keys = [:filter, :projection, :paging, :sorting]

    if filter.keys.map(&:to_sym).intersect?(outer_keys)
      keys = outer_keys.join(', ')
      return errors.add(:filter, "must be an inner filter, cannot contain any of #{keys}")
    end

    # The filter can only be checked by the generator of a valid export_type.
    return unless EXPORT_TYPE_IMPLEMENTATIONS.key?(export_type)

    # Check the filter is valid without executing the actual query
    begin
      build_generator.filter_as_relation.to_sql
    rescue StandardError => e
      errors.add(:filter, e.message.to_s)
    end
  end
end
