# frozen_string_literal: true

module BawWorkers
  module Export
    module CamtrapDp
      module Table
        # Represents a row in the `observations` table of the Camtrap Data Package.
        #
        # Attributes are defined in schema order (required for CSV validation).
        class Observation < BawWorkers::Dry::OrderedStruct
          Types = BawWorkers::Export::CamtrapDp::Types

          # Our observations are media-based by default; we don't currently support event-based observations.
          OBSERVATION_LEVEL = 'media'

          # Unique identifier of the observation.
          attribute :observationID, Types::Coercible::String

          # Identifier of the deployment the observation belongs to. Foreign key to `deployments.deploymentID`.
          attribute :deploymentID, Types::Coercible::String

          # Identifier of the media file that was classified. Only applicable for media-based observations (`observationLevel` = `media`). Foreign key to `media.mediaID`.
          attribute? :mediaID, Types::Coercible::String

          # Identifier of the event the observation belongs to. Facilitates linking event-based and media-based observations with a permanent identifier.
          attribute? :eventID, Types::String

          # Date and time at which the event started. Formatted as an ISO 8601 string with timezone designator (`YYYY-MM-DDThh:mm:ssZ` or `YYYY-MM-DDThh:mm:ss¬±hh:mm`).
          attribute :eventStart, Types::UtcTimeMicroseconds

          # Date and time at which the event ended. Formatted as an ISO 8601 string with timezone designator (`YYYY-MM-DDThh:mm:ssZ` or `YYYY-MM-DDThh:mm:ss¬±hh:mm`).
          attribute :eventEnd, Types::UtcTimeMicroseconds

          # Level at which the observation was classified. `media` for media-based observations that are directly associated with a media file (`mediaID`). These are especially useful for machine learning and don't need to be mutually exclusive (e.g. multiple classifications are allowed). `event` for event-based observations that consider an event (comprising a collection of media files). These are especially useful for ecological research and should be mutually exclusive, so that their `count` can be summed.
          attribute :observationLevel, Types::String.enum('media', 'event')

          # Type of the observation. All categories in this vocabulary have to be understandable from an AI point of view. `unknown` describes classifications with a `classificationProbability` below some predefined threshold i.e. neither humans nor AI can say what was recorded.
          attribute :observationType,
            Types::String.enum('animal', 'human', 'vehicle', 'blank', 'unknown', 'unclassified')

          # Type of the device setup action (if any) associated with the observation.
          attribute? :deviceSetupType, Types::String.enum('setup', 'calibration')

          # Scientific name of the observed individual(s).
          attribute? :scientificName, Types::String

          # Number of observed individuals (optionally of given life stage, sex and behavior).
          attribute? :count, Types::Integer

          # Age class or life stage of the observed individual(s).
          attribute? :lifeStage, Types::String.enum('adult', 'subadult', 'juvenile')

          # Sex of the observed individual(s)
          attribute? :sex, Types::String.enum('female', 'male')

          # Dominant behavior of the observed individual(s), preferably expressed as controlled values (e.g. grazing, browsing, rooting, vigilance, running, walking). Formatted as a pipe (`|`) separated list for multiple values, with the dominant behavior listed first.
          attribute? :behavior, Types::String

          # Identifier of the observed individual.
          attribute? :individualID, Types::String

          # Distance from the device to the observed individual identified by `individualID`. Expressed in meters. Required for distance analyses (e.g. [Howe et al. 2017](https://doi.org/10.1111/2041-210X.12790)) and random encounter modelling (e.g. [Rowcliffe et al. 2011](https://doi.org/10.1111/j.2041-210X.2011.00094.x)).
          attribute? :individualPositionRadius, Types::Coercible::Float

          # Angular distance from the device view centerline to the observed individual identified by `individualID`. Expressed in degrees, with negative values left, `0` straight ahead and positive values right. Required for distance analyses (e.g. [Howe et al. 2017](https://doi.org/10.1111/2041-210X.12790)) and random encounter modelling (e.g. [Rowcliffe et al. 2011](https://doi.org/10.1111/j.2041-210X.2011.00094.x)).
          attribute? :individualPositionAngle, Types::Coercible::Float

          # Average movement speed of the observed individual identified by `individualID`. Expressed in meters per second. Required for random encounter modelling (e.g. [Rowcliffe et al. 2016](https://doi.org/10.1002/rse2.17)).
          attribute? :individualSpeed, Types::Coercible::Float

          # Horizontal position of the top-left corner of a bounding box that encompasses the observed individual(s) in the media file identified by `mediaID`. Or the horizontal position of an object in that media file. Measured from the left and relative to media file width.
          attribute? :bboxX, Types::Coercible::Float

          # Vertical position of the top-left corner of a bounding box that encompasses the observed individual(s) in the media file identified by `mediaID`. Or the vertical position of an object in that media file. Measured from the top and relative to the media file height.
          attribute? :bboxY, Types::Coercible::Float

          # Width of a bounding box that encompasses the observed individual(s) in the media file identified by `mediaID`. Measured from the left of the bounding box and relative to the media file width.
          attribute? :bboxWidth, Types::Coercible::Float

          # Height of the bounding box that encompasses the observed individual(s) in the media file identified by `mediaID`. Measured from the top of the bounding box and relative to the media file height.
          attribute? :bboxHeight, Types::Coercible::Float

          # Start of the observation within the media file identified by `mediaID`, expressed in seconds from the beginning of the media file, with an optional fractional part for milliseconds or finer. Only applicable for media-based observations (`observationLevel` = `media`). Leave empty if the observation applies to the whole media file.
          attribute? :startTime, Types::Coercible::Decimal

          # End of the observation within the media file identified by `mediaID`, expressed in seconds from the beginning of the media file, with an optional fractional part for milliseconds or finer. Only applicable for media-based observations (`observationLevel` = `media`). Must be equal to or greater than `startTime`.
          attribute? :endTime, Types::Coercible::Decimal

          # Lower limit of the frequency range over which the observation applies. Expressed in Hertz. Must be lower than frequencyHigh.
          attribute? :frequencyLow, Types::Coercible::Float

          # Higher limit of the frequency range over which the observation applies. Expressed in Hertz. Must be higher than frequencyHigh.
          attribute? :frequencyHigh, Types::Coercible::Float

          # Method (most recently) used to classify the observation.
          attribute? :classificationMethod, Types::String.enum('human', 'machine')

          # Name or identifier of the person or AI algorithm that (most recently) classified the observation.
          attribute? :classifiedBy, Types::String

          # Date and time of the (most recent) classification. Formatted as an ISO 8601 string with timezone designator (`YYYY-MM-DDThh:mm:ssZ` or `YYYY-MM-DDThh:mm:ss¬±hh:mm`).
          attribute? :classificationTimestamp, Types::UtcTimeSeconds

          # Degree of certainty of the (most recent) classification. Expressed as a probability, with `1` being maximum certainty. Omit or provide an approximate probability for human classifications.
          attribute? :classificationProbability, Types::Coercible::Float

          # A confirmation that the classified species was observed via other means. Not related to our idea of confirmations. https://github.com/tdwg/camtrap-dp/issues/453
          attribute? :classificationConfirmation, Types::String.enum('captured', 'heardOnSite', 'seenOnSite')

          # Tag(s) associated with the observation. Formatted as a pipe (`|`) separated list for multiple values, with values optionally formatted as `key:value` pairs.
          attribute? :observationTags, Types::String

          # Comments or notes about the observation.
          attribute? :observationComments, Types::String

          def self.anchored_union(*patterns)
            /\A#{Regexp.union(patterns)}\z/
          end

          TYPE_OF_ANIMAL = [
            'species_name',
            'common_name'
          ]
          # Determines which tagging is primary; unlisted tag types sort last.
          TAG_TYPE_SORT_ORDER = {
            'species_name' => 0,
            'common_name' => 1,
            'general' => 2
          }.freeze
          GENERAL_TEXT_UNKNOWN = anchored_union(
            /unknown/i,
            /unknown_\d+/i,
            /unsure/i
          )
          GENERAL_TEXT_HUMAN = anchored_union(
            /baby/i,
            /human voice/i
          )
          GENERAL_TEXT_VEHICLE = anchored_union(
            /airplane/i,
            /boat/i,
            /car/i,
            /chainsaw/i,
            /engine/i,
            /helicopter/i,
            /motor/i,
            /train/i,
            /train passing/i,
            /train horn/i,
            /machine generated/i,
            /vehicle/i
          )

          # Temporary solution; remove after https://github.com/QutEcoacoustics/baw-server/issues/1009.
          def self.observation_type(tag)
            return 'unclassified' if tag.nil?

            case [tag.type_of_tag, tag.text]
            in [type, _] if TYPE_OF_ANIMAL.include?(type)
              'animal'
            in ['general', GENERAL_TEXT_UNKNOWN]
              'unknown'
            in ['general', GENERAL_TEXT_HUMAN]
              'human'
            in ['general', GENERAL_TEXT_VEHICLE]
              'vehicle'
            else
              'unclassified'
            end
          end

          # Return a concatenated description of the text for the primary
          # tag (if not a species tag) and the 'type' and 'text' for each
          # additional tag, or nil if there is nothing to describe.
          #
          # @param primary_tag [Tag] the primary tag to summarise.
          # @param additional_tags [Array<Tag>] any additional tags to include in the summary
          def self.observation_comments(primary_tag, additional_tags)
            [
              observation_comments_primary_tag(primary_tag),
              observation_comments_additional_tags(additional_tags)
            ].compact.join('; ').presence
          end

          # Observation rows have a scientificName field, but no general 'text'
          # field. So if the primary tag is not a species_name, we want to show its
          # 'text' in the observationComments field.
          def self.observation_comments_primary_tag(primary_tag)
            return if primary_tag.nil? || primary_tag.type_of_tag == 'species_name'

            "Text: #{primary_tag.text}"
          end

          def self.observation_comments_additional_tags(additional_tags)
            return if additional_tags.blank?

            string = additional_tags
              .map { |additional_tag| "type: #{additional_tag.type_of_tag}, text: #{additional_tag.text}" }
              .join('; ')

            "Additional tags: #{string}"
          end

          # Fields not covered by the standard that we would like to include in the export:
          #
          # audio_event.score - The score is unbounded and not a probability, so it cannot be used for classificationProbability.
          # verifications - e.g. verification_correct count, ratio of correct to total verifications etc.#
          #
          # See Camtrap DP FAQ for ways to include additional fields https://camtrap-dp.tdwg.org/faq/#measurements;
          # either as key:value pairs in the observationTags field, or as a custom table with a schema.  Also see the
          # community feedback issue from the bioacoustic extension report https://github.com/tdwg/camtrap-dp/issues/457
          #
          # @param audio_event [AudioEvent] the audio event to map
          # @param deployment [DeploymentAccumulator::Deployment] the deployment metadata for the audio event; its
          #   `ensure_timezone` method applies the forced UTC offset, site timezone, or UTC fallback.
          # @return [Observation] the observation struct with the mapped values
          def self.mapping(audio_event, deployment)
            audio_recording = audio_event.audio_recording

            primary_tagging, *additional_taggings = audio_event.taggings.sort_by { |tagging|
              TAG_TYPE_SORT_ORDER.fetch(tagging.tag.type_of_tag, TAG_TYPE_SORT_ORDER.size)
            }
            primary_tag = primary_tagging&.tag

            if primary_tagging.present?
              classification_method = audio_event.provenance&.machine_generated? ? 'machine' : nil
              classified_by = audio_event.provenance&.name || primary_tagging.creator.full_name
              classification_timestamp = deployment.ensure_timezone(primary_tagging.created_at)
            end

            scientific_name = primary_tag.text if primary_tag&.type_of_tag == 'species_name'

            observation_type = observation_type(primary_tag)
            observation_comments = observation_comments(primary_tag, additional_taggings.map(&:tag))

            # Drop nil values before initializing the struct to prevent type errors.
            attributes = {
              observationID: audio_event.global_identifier,
              deploymentID: deployment.site.global_identifier,
              mediaID: audio_recording.global_identifier,
              # eventID:,
              eventStart: deployment.ensure_timezone(audio_event.start_date),
              eventEnd: deployment.ensure_timezone(audio_event.end_date),
              observationLevel: OBSERVATION_LEVEL,
              observationType: observation_type,
              # deviceSetupType:,
              scientificName: scientific_name,
              # count:,
              # lifeStage:,
              # sex:,
              # behavior:,
              # individualID:,
              # individualPositionRadius:,
              # individualPositionAngle:,
              # individualSpeed:,
              # bboxX:,
              # bboxY:,
              # bboxWidth:,
              # bboxHeight:,
              startTime: audio_event.start_time_seconds,
              endTime: audio_event.end_time_seconds,
              frequencyLow: audio_event.low_frequency_hertz,
              frequencyHigh: audio_event.high_frequency_hertz,
              classificationMethod: classification_method,
              classifiedBy: classified_by,
              classificationTimestamp: classification_timestamp,
              # classificationProbability:,
              # classificationConfirmation:,
              # observationTags:,
              observationComments: observation_comments
            }.compact

            Observation.new(attributes)
          end
        end
      end
    end
  end
end
