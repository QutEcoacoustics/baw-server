# frozen_string_literal: true

describe Filter::Models::Association do
  subject(:association) { Filter::Models::Association.new(from:, to:, on:, available:) }

  let(:from) { AudioEvent.arel_table }
  let(:to) { Verification }
  let(:on) { from[:id].eq(to.arel_table[:audio_event_id]) }
  let(:available) { true }

  it 'represents a to-many child association' do
    expect(association.arity).to eq(:many)
    expect(association).to be_to_many
    expect(association).not_to be_to_one
    expect(association.names).to eq([:verifications])
    expect(association.to_model).to eq(Verification)
    expect(association.to_arel_table).to eq(Verification.arel_table)
  end

  it 'exposes the joined column' do
    expect(association.joining_columns).to eq(['audio_event_id'])
  end

  it 'Uses the table_name for the association by default' do
    association = Filter::Models::Association.new(
      from: AudioEvent.arel_table, to: Tagging.arel_table,
      on: AudioEvent.arel_table[:id].eq(Tagging.arel_table[:audio_event_id]),
      available: true
    )

    expect(association.names).to eq([:audio_events_tags])
  end

  context 'with names' do
    subject(:association) { Filter::Models::Association.new(from:, to:, on:, available:, names:) }

    let(:to) { Tagging }
    let(:names) { [:audio_events_tags, :taggings] }

    it 'responds to every configured name' do
      expect(association.names).to eq([:audio_events_tags, :taggings])
      expect(association.names).to be_frozen
      expect(association.to_arel_table).to eq(Tagging.arel_table)
    end

    it 'treats the names as a complete list' do
      expect(association.with(names: [:taggings]).names).to eq([:taggings])
    end

    it 'falls back to the table name when names are nil' do
      expect(association.with(names: nil).names).to eq([:audio_events_tags])
    end

    it 'keeps the names when copied' do
      expect(association.with(available: false).names).to eq([:audio_events_tags, :taggings])
    end

    it 'derives the default name from the target' do
      expect(Filter::Models::Association.default_name(Tagging)).to eq(:audio_events_tags)
      expect(Filter::Models::Association.default_name(Tagging.arel_table)).to eq(:audio_events_tags)
      expect(Filter::Models::Association.default_name('not a join')).to be_nil
    end

    [[], :taggings, 'taggings', ['taggings'], [:audio_events_tags, 'taggings'], [1], [nil]].each do |invalid_names|
      it "rejects invalid names #{invalid_names.inspect}" do
        expect { association.with(names: invalid_names) }.to raise_error(
          CustomErrors::FilterSettingsError, /Association `names` must be a non-empty array of symbols/
        )
      end
    end

    it 'rejects duplicate names' do
      expect { association.with(names: [:taggings, :taggings]) }.to raise_error(
        CustomErrors::FilterSettingsError, /Association `names` must be unique/
      )
    end

    it 'rejects a name that cannot be used as the prefix of a dotted field' do
      expect { association.with(names: [:'audio_events.tags']) }.to raise_error(
        CustomErrors::FilterSettingsError, /The `audio_events.tags` association name cannot contain a `.`/
      )
    end

    [:and, :or, :not, :eq, :all, :none, :any].each do |name|
      it "rejects the reserved name `#{name}`" do
        expect { association.with(names: [:audio_events_tags, name]) }.to raise_error(
          CustomErrors::FilterSettingsError, /The `#{name}` association name cannot be a reserved filter key/
        )
      end
    end
  end

  it 'defaults to a frozen empty associations array' do
    expect(association.associations).to eq([])
    expect(association.associations).to be_frozen
  end

  context 'with nested associations' do
    let(:grandchild) do
      Filter::Models::Association.new(
        from: Tag.arel_table, to: Tagging,
        on: Tag.arel_table[:id].eq(Tagging.arel_table[:tag_id]), available: true
      )
    end
    let(:child) do
      Filter::Models::Association.new(
        from: Verification.arel_table, to: Tag,
        on: Verification.arel_table[:tag_id].eq(Tag.arel_table[:id]), available: true,
        associations: [grandchild]
      )
    end
    let(:associations) { [child] }

    it 'preserves the hierarchy and source table of each join' do
      parent = association.with(associations:)

      expect(parent.associations).to eq([child])
      expect(child.from).to eq(parent.to_arel_table)
      expect(child.associations).to eq([grandchild])
      expect(grandchild.from).to eq(child.to_arel_table)
    end

    it 'keeps arity local to each join' do
      expect(association.with(associations:)).to be_to_many
      expect(child).to be_to_one
      expect(grandchild).to be_to_many
    end

    it 'retains and freezes the caller array' do
      parent = association.with(associations:)

      expect(parent.associations).to equal(associations)
      expect(associations).to be_frozen
      expect(parent.associations).to eq([child])
      expect { associations.clear }.to raise_error(FrozenError)
    end

    it 'preserves children when copying the parent' do
      copy = association.with(associations:).with(available: false)

      expect(copy.associations).to eq([child])
      expect(copy.available).to be(false)
    end

    it 'rejects a child association whose `from` is not the same as the parent\'s `to`' do
      expect { association.with(associations: [grandchild]) }.to raise_error(
        CustomErrors::FilterSettingsError, /Each child association's `from` must match the parent's joined table/
      )
    end

    it 'normalizes nil associations to an empty frozen array' do
      parent = association.with(associations: nil)

      expect(parent.associations).to eq([])
      expect(parent.associations).to be_frozen
    end

    [{}, [Verification]].each do |invalid_associations|
      it "rejects invalid associations #{invalid_associations.inspect}" do
        expect { association.with(associations: invalid_associations) }.to raise_error(
          CustomErrors::FilterSettingsError, /Association `associations` must be an array of Associations/
        )
      end
    end
  end

  context 'with a parent association' do
    let(:to) { AudioRecording }
    let(:on) { from[:audio_recording_id].eq(to.arel_table[:id]) }

    it 'recognizes the joined primary key as to-one' do
      expect(association.arity).to eq(:one)
      expect(association).to be_to_one
      expect(association).not_to be_to_many
    end
  end

  context 'with a reversed equality' do
    let(:on) { to.arel_table[:audio_event_id].eq(from[:id]) }

    it 'still classifies the joined side' do
      expect(association.arity).to eq(:many)
      expect(association.joining_columns).to eq(['audio_event_id'])
    end
  end

  context 'with a composite join' do
    let(:from) { Tagging.arel_table }
    let(:on) do
      from[:audio_event_id].eq(to.arel_table[:audio_event_id])
        .and(to.arel_table[:tag_id].eq(from[:tag_id]))
    end

    it 'exposes every joined column' do
      expect(association.equalities.size).to eq(2)
      expect(association.joining_columns).to eq(['audio_event_id', 'tag_id'])
    end

    # verifications are unique per audio_event_id, tag_id and creator_id
    it 'does not assume part of a composite unique key is unique' do
      expect(association.arity).to eq(:many)
    end

    it 'flattens nested and nodes' do
      equalities = on.children
      association = Filter::Models::Association.new(
        from:, to:, on: Arel::Nodes::And.new([Arel::Nodes::And.new(equalities)]), available:
      )

      expect(association.equalities).to eq(equalities)
    end

    context 'when the join covers a composite unique index' do
      let(:from) { Verification.arel_table }
      let(:to) { Tagging }

      # taggings are unique per audio_event_id and tag_id
      it 'recognizes the composite unique key as to-one' do
        expect(association.arity).to eq(:one)
      end
    end

    context 'when the join covers a composite primary key' do
      before do
        allow(ActiveRecord::Base.connection_pool.schema_cache)
          .to receive(:primary_keys).with('verifications').and_return(['audio_event_id', 'tag_id'])
      end

      it 'recognizes the composite primary key as to-one' do
        expect(association.arity).to eq(:one)
      end
    end
  end

  context 'with a one-to-one association' do
    let(:from) { AudioRecording.arel_table }
    let(:to) { HarvestItem }
    let(:on) { from[:id].eq(to.arel_table[:audio_recording_id]) }

    it 'recognizes the unique foreign key as to-one' do
      expect(association.arity).to eq(:one)
    end

    context 'without a unique index' do
      before do
        allow(ActiveRecord::Base.connection_pool.schema_cache).to receive(:indexes).with('harvest_items').and_return([])
      end

      it 'does not trust has_one without database uniqueness' do
        expect(association.arity).to eq(:many)
      end
    end
  end

  context 'with a bare join table' do
    let(:from) { Site.arel_table }
    let(:to) { Arel::Table.new(:projects_sites) }
    let(:on) { from[:id].eq(to[:site_id]) }
    let(:available) { false }

    it 'preserves unavailable join steps and classifies them as to-many' do
      expect(association.names).to eq([:projects_sites])
      expect(association.to_model).to be_nil
      expect(association.to_arel_table).to eq(to)
      expect(association.available).to be(false)
      expect(association.arity).to eq(:many)
    end

    it 'retains children reached through an unavailable join table' do
      child = Filter::Models::Association.new(
        from: to, to: Project,
        on: to[:project_id].eq(Project.arel_table[:id]), available: true
      )
      parent = association.with(associations: [child])

      expect(parent.available).to be(false)
      expect(parent.associations).to eq([child])
      expect(child.from).to eq(parent.to_arel_table)
      expect(child).to be_to_one
    end
  end

  context 'with unique index metadata' do
    let(:index) do
      ActiveRecord::ConnectionAdapters::IndexDefinition.new(
        'verifications', 'test_index', true, ['audio_event_id']
      )
    end

    before do
      allow(ActiveRecord::Base.connection_pool.schema_cache)
        .to receive(:indexes).with('verifications').and_return([index])
    end

    it 'recognizes an unconditional single-column unique index' do
      expect(association.arity).to eq(:one)
    end

    context 'with an invalid index left by a failed concurrent build' do
      let(:index) do
        ActiveRecord::ConnectionAdapters::IndexDefinition.new(
          'verifications', 'test_index', true, ['audio_event_id'], valid: false
        )
      end

      it 'does not assume the joined column is unique' do
        expect(association.arity).to eq(:many)
      end
    end

    context 'with a partial index' do
      let(:index) do
        ActiveRecord::ConnectionAdapters::IndexDefinition.new(
          'verifications', 'test_index', true, ['audio_event_id'], where: "confirmed = 'correct'"
        )
      end

      it 'does not assume uniqueness outside the index predicate' do
        expect(association.arity).to eq(:many)
      end
    end

    context 'with a composite index' do
      let(:index) do
        ActiveRecord::ConnectionAdapters::IndexDefinition.new(
          'verifications', 'test_index', true, ['audio_event_id', 'tag_id']
        )
      end

      it 'does not assume the joined column alone is unique' do
        expect(association.arity).to eq(:many)
      end
    end

    context 'with a non-unique index' do
      let(:index) do
        ActiveRecord::ConnectionAdapters::IndexDefinition.new(
          'verifications', 'test_index', false, ['audio_event_id']
        )
      end

      it 'does not assume the joined column is unique' do
        expect(association.arity).to eq(:many)
      end
    end

    context 'with an expression index' do
      let(:index) do
        ActiveRecord::ConnectionAdapters::IndexDefinition.new(
          'verifications', 'test_index', true, '(audio_event_id + 1)'
        )
      end

      it 'does not assume the joined column is unique' do
        expect(association.arity).to eq(:many)
      end
    end
  end

  context 'with a composite primary key' do
    before do
      schema = ActiveRecord::Base.connection_pool.schema_cache
      allow(schema).to receive(:primary_keys).with('verifications').and_return(['audio_event_id', 'tag_id'])
      allow(schema).to receive(:indexes).with('verifications').and_return([])
    end

    it 'does not assume one part of the key is unique' do
      expect(association.arity).to eq(:many)
    end
  end

  context 'with invalid settings' do
    [:and, :or, :not, :eq, :all, :none, :any].each do |name|
      it "rejects the reserved joined name `#{name}` before checking the schema" do
        to_arel_table = Arel::Table.new(name)

        expect {
          Filter::Models::Association.new(
            from:, to: to_arel_table, on: from[:id].eq(to_arel_table[:id]), available:
          )
        }.to raise_error(
          CustomErrors::FilterSettingsError, /The `#{name}` association name cannot be a reserved filter key/
        )
      end
    end

    context 'with an invalid source' do
      let(:from) { AudioEvent }
      let(:on) { AudioEvent.arel_table[:id].eq(Verification.arel_table[:audio_event_id]) }

      it 'raises a settings error' do
        expect { association }.to raise_error(
          CustomErrors::FilterSettingsError, /Association `from` must be an Arel::Table/
        )
      end
    end

    context 'with an invalid target' do
      let(:to) { Object }
      let(:on) { from[:id].eq(Verification.arel_table[:audio_event_id]) }

      it 'raises a settings error' do
        expect { association }.to raise_error(
          CustomErrors::FilterSettingsError, /Association `to` must be an ActiveRecord model or an Arel::Table/
        )
      end
    end

    context 'with invalid availability' do
      let(:available) { nil }

      it 'raises a settings error' do
        expect { association }.to raise_error(
          CustomErrors::FilterSettingsError, /Association `available` must be true or false/
        )
      end
    end

    context 'with a non-equality predicate' do
      let(:on) { from[:id].gt(Verification.arel_table[:audio_event_id]) }

      it 'raises a settings error' do
        expect { association }.to raise_error(
          CustomErrors::FilterSettingsError, /Association on must be an equality between two column attributes/
        )
      end
    end

    context 'with a literal instead of a column' do
      let(:on) { from[:id].eq(1) }

      it 'raises a settings error' do
        expect { association }.to raise_error(
          CustomErrors::FilterSettingsError, /Association on must be an equality between two column attributes/
        )
      end
    end

    context 'with an unrelated table' do
      let(:on) { AudioRecording.arel_table[:id].eq(Verification.arel_table[:audio_event_id]) }

      it 'raises a settings error' do
        expect { association }.to raise_error(
          CustomErrors::FilterSettingsError, /Association `on` must join `from` to `to`/
        )
      end
    end

    context 'with an unaliased self join' do
      let(:to) { AudioEvent }
      let(:on) { from[:id].eq(from[:id]) }

      it 'rejects the ambiguous join direction' do
        expect { association }.to raise_error(
          CustomErrors::FilterSettingsError, /Association `on` must join `from` to `to`/
        )
      end
    end

    context 'with a missing joined column' do
      let(:on) { from[:id].eq(Verification.arel_table[:banana]) }

      it 'raises a settings error' do
        expect { association }.to raise_error(
          CustomErrors::FilterSettingsError, /Association column `verifications.banana` does not exist/
        )
      end
    end

    context 'with a missing source column' do
      let(:on) { from[:banana].eq(Verification.arel_table[:audio_event_id]) }

      it 'raises a settings error' do
        expect { association }.to raise_error(
          CustomErrors::FilterSettingsError, /Association column `audio_events.banana` does not exist/
        )
      end
    end

    context 'with an empty composite join' do
      let(:on) { Arel::Nodes::And.new([]) }

      it 'raises a settings error' do
        expect { association }.to raise_error(
          CustomErrors::FilterSettingsError, /Association on must be an equality between two column attributes/
        )
      end
    end

    context 'with an or instead of an and' do
      let(:on) do
        from[:id].eq(Verification.arel_table[:audio_event_id])
          .or(from[:id].eq(Verification.arel_table[:tag_id]))
      end

      it 'raises a settings error' do
        expect { association }.to raise_error(
          CustomErrors::FilterSettingsError, /Association on must be an equality between two column attributes/
        )
      end
    end

    context 'with a non-equality in a composite join' do
      let(:on) do
        from[:id].eq(Verification.arel_table[:audio_event_id])
          .and(from[:id].gt(Verification.arel_table[:tag_id]))
      end

      it 'raises a settings error' do
        expect { association }.to raise_error(
          CustomErrors::FilterSettingsError, /Association on must be an equality between two column attributes/
        )
      end
    end

    context 'with an unrelated table in a composite join' do
      let(:on) do
        from[:id].eq(Verification.arel_table[:audio_event_id])
          .and(AudioRecording.arel_table[:id].eq(Verification.arel_table[:tag_id]))
      end

      it 'raises a settings error' do
        expect { association }.to raise_error(
          CustomErrors::FilterSettingsError, /Association `on` must join `from` to `to`/
        )
      end
    end

    context 'with a missing column in a composite join' do
      let(:on) do
        from[:id].eq(Verification.arel_table[:audio_event_id])
          .and(from[:id].eq(Verification.arel_table[:banana]))
      end

      it 'raises a settings error' do
        expect { association }.to raise_error(
          CustomErrors::FilterSettingsError, /Association column `verifications.banana` does not exist/
        )
      end
    end
  end
end
