# frozen_string_literal: true

describe BawWorkers::Export::CamtrapDp::Table::Observation do
  subject(:observation) { BawWorkers::Export::CamtrapDp::Table::Observation }

  let(:observation_row) do
    row = observation.mapping(audio_event, deployment).ordered_values
    observation.attribute_names.zip(row).to_h
  end

  describe '.mapping' do
    create_audio_recordings_hierarchy
    prepare_provenance

    let(:audio_event) { create(:audio_event, audio_recording:, creator: writer_user) }

    let(:expected_observation_row_base) {
      {
        observationID: audio_event.global_identifier,
        deploymentID: site.global_identifier,
        mediaID: audio_recording.global_identifier,
        observationLevel: 'media',
        startTime: audio_event.start_time_seconds,
        endTime: audio_event.end_time_seconds,
        frequencyLow: audio_event.low_frequency_hertz,
        frequencyHigh: audio_event.high_frequency_hertz
      }
    }

    let(:deployment) { BawWorkers::Export::CamtrapDp::DeploymentAccumulator.new.add_or_update(audio_event) }

    def observation_comments(taggings)
      comment_string = taggings
        .map { |tagging| "type: #{tagging.tag.type_of_tag}, text: #{tagging.tag.text}" }
        .join('; ')

      "Additional tags: #{comment_string}"
    end

    it 'maps the audio event interval and frequency bounds' do
      expect(observation_row).to include(expected_observation_row_base)
    end

    it 'maps machine classification details from audio event provenance' do
      audio_event.update!(provenance:)
      create(:tagging, audio_event:, tag: create(:tag_taxonomic_true_species, creator: writer_user),
        creator: writer_user)

      expect(observation_row).to include(classificationMethod: 'machine', classifiedBy: provenance.name)
    end

    context 'with no taggings' do
      it 'creates an unclassified observation if there are no taggings' do
        expect(observation_row).to include(
          observationType: 'unclassified',
          scientificName: nil,
          classificationMethod: nil,
          classifiedBy: nil,
          classificationTimestamp: nil,
          observationComments: nil
        )
      end
    end

    context 'with multiple taggings' do
      it 'creates an observation with the highest priority tag' do
        species_tagging = create(:tagging, audio_event:, tag: create(:tag_taxonomic_true_species, creator: writer_user),
          creator: writer_user)
        additional_taggings = [
          create(:tagging, audio_event:, tag: create(:tag_taxonomic_true_common, creator: writer_user),
            creator: writer_user),
          create(:tagging, audio_event:, tag: create(:tag, creator: writer_user),
            creator: writer_user)
        ]

        expect(observation_row).to include(
          expected_observation_row_base,
          observationType: 'animal',
          scientificName: species_tagging.tag.text,
          classifiedBy: writer_user.full_name,
          observationComments: observation_comments(additional_taggings)
        )
      end
    end

    context 'with a common name tag' do
      it 'leaves the scientific name blank for a common-name tag' do
        tagging = create(:tagging, audio_event:, tag: create(:tag_taxonomic_true_common, creator: writer_user),
          creator: writer_user)

        expect(observation_row).to include(
          observationType: 'animal',
          scientificName: nil,
          observationComments: "Text: #{tagging.tag.text}"
        )
      end
    end
  end

  describe '.observation_type' do
    it 'maps taxonomic tags to animal', :aggregate_failures do
      expect(observation.observation_type(build(
        :tag,
        type_of_tag: 'species_name',
        text: 'Species test',
        is_taxonomic: true
      ))).to eq('animal')

      expect(observation.observation_type(build(
        :tag,
        type_of_tag: 'common_name',
        text: 'Common test',
        is_taxonomic: true
      ))).to eq('animal')
    end

    it 'maps known general tags to their observation types', :aggregate_failures do
      expect(observation.observation_type(build(
        :tag,
        type_of_tag: 'general',
        text: 'unknown'
      ))).to eq('unknown')

      expect(observation.observation_type(build(
        :tag,
        type_of_tag: 'general',
        text: 'Human Voice'
      ))).to eq('human')

      expect(observation.observation_type(build(
        :tag,
        type_of_tag: 'general',
        text: 'chainsaw'
      ))).to eq('vehicle')
    end

    it 'maps unmatched general tags to unclassified' do
      expect(observation.observation_type(build(
        :tag,
        type_of_tag: 'general',
        text: 'weather'
      ))).to eq('unclassified')
    end
  end

  describe '.observation_comments' do
    let(:species_tag) { build(:tag, type_of_tag: 'species_name', text: 'Species test', is_taxonomic: true) }
    let(:common_tag) { build(:tag, type_of_tag: 'common_name', text: 'Common test', is_taxonomic: true) }
    let(:general_tag) { build(:tag, type_of_tag: 'general', text: 'weather') }

    it 'returns nil for a species tag with no additional tags' do
      expect(observation.observation_comments(species_tag, [])).to be_nil
    end

    it 'joins the primary tag text with the additional tags' do
      expect(observation.observation_comments(common_tag, [general_tag])).to eq(
        'Text: Common test; Additional tags: type: general, text: weather'
      )
    end
  end
end
