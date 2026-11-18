# frozen_string_literal: true

module Filter
  module Models
    # A directed join from `from` (an Arel table) to `to` (a model class or an Arel table).
    # Whether this join is to-one or to-many is derived from unique constraints (see {#arity}).
    #
    # @param from [Arel::Table] the source table
    # @param to [Class<ActiveRecord::Base>, Arel::Table] the target model class or table
    # @param on [Arel::Nodes::Equality, Arel::Nodes::And] a column equality, or a conjunction of column equalities
    # @param available [Boolean] whether this association is exposed in the public filter API
    # @param associations [Array<Association>] nested associations continuing from the joined table
    # @param names [Array<Symbol>] public API scope keys and dotted field prefixes.
    #   Defaults to the joined table name. Given names replace the default;
    #   include the joined table name to keep it available.
    Association = Data.define(:from, :to, :on, :available, :associations, :names) {
      # Called before the instance is initialized, so `to` has not been validated yet.
      # @return [Symbol, nil] the joined table name, or nil if `to` is invalid.
      def self.default_name(to)
        table = to.is_a?(Arel::Table) ? to : to.try(:arel_table)
        table&.name&.to_sym
      end

      # @param from [Arel::Table] the source table
      # @param to [Class<ActiveRecord::Base>, Arel::Table] the target model class or table
      # @param on [Arel::Nodes::Equality, Arel::Nodes::And] a column equality, or a conjunction of column equalities
      # @param available [Boolean] whether this association is exposed in the public filter API
      # @param associations [Array<Association>, nil] nested associations; nil becomes an empty array
      # @param names [Array<Symbol>, nil] public API names; nil defaults to the joined table name
      def initialize(from:, to:, on:, available:, associations: [], names: nil) # rubocop:disable Metrics/ParameterLists
        super(
          from:, to:, on:, available:,
          associations: (associations || []).freeze,
          names: (names.nil? ? [self.class.default_name(to)] : names).freeze
        )

        validate_settings!
        validate_names!
        validate_on!
        validate_columns!
        validate_associations!
      end

      # The Arel table for `to`.
      # @return [Arel::Table]
      def to_arel_table
        to.is_a?(Arel::Table) ? to : to.arel_table
      end

      # The model behind the join.
      # @return [Class<ActiveRecord::Base>, nil] nil if `to` is an Arel table.
      def to_model
        to unless to.is_a?(Arel::Table)
      end

      # The column equalities that make up `on`.
      # @return [Array<Arel::Nodes::Node>]
      def equalities
        flatten_and(on)
      end

      # @return [Array<String>] The names of the columns we're joining to, in `on` order.
      def joining_columns
        equalities.map { |equality| to_attribute(equality).name.to_s }
      end

      # Derived from database uniqueness constraints rather than stored, because
      # Data instances are frozen. The schema cache makes repeat lookups cheap.
      # @return [Symbol] :one or :many
      def arity
        unique_key?(schema_cache, to_arel_table.name, joining_columns) ? :one : :many
      end

      # Can at most one joined row match a row in `from`?
      # @return [Boolean]
      def to_one?
        arity == :one
      end

      # Can multiple joined rows match a row in `from`?
      # @return [Boolean]
      def to_many?
        arity == :many
      end

      private

      # The pool's schema cache is shared and only checks out a connection on a
      # cache miss (or never, when a schema cache dump is loaded).
      def schema_cache
        ActiveRecord::Base.connection_pool.schema_cache
      end

      def validate_settings!
        unless from.is_a?(Arel::Table)
          raise CustomErrors::FilterSettingsError, 'Association `from` must be an Arel::Table'
        end

        unless to.is_a?(Arel::Table) || (to.is_a?(Class) && to < ActiveRecord::Base)
          raise CustomErrors::FilterSettingsError,
            'Association `to` must be an ActiveRecord model or an Arel::Table'
        end

        return if [true, false].include?(available)

        raise CustomErrors::FilterSettingsError, 'Association `available` must be true or false'
      end

      def validate_names!
        unless names.is_a?(Array) && names.any? && names.all?(Symbol)
          raise CustomErrors::FilterSettingsError,
            'Association `names` must be a non-empty array of symbols'
        end

        raise CustomErrors::FilterSettingsError, 'Association `names` must be unique' if names.uniq.size != names.size

        names.each do |name|
          if Validate::RESERVED_NAMES.include?(name)
            raise CustomErrors::FilterSettingsError,
              "The `#{name}` association name cannot be a reserved filter key"
          end

          # dotted field names are split at the first `.` to find the association
          if name.to_s.include?('.')
            raise CustomErrors::FilterSettingsError,
              "The `#{name}` association name cannot contain a `.`"
          end
        end
      end

      def validate_on!
        unless equalities.any? && equalities.all? { |equality| column_equality?(equality) }
          raise CustomErrors::FilterSettingsError,
            'Association on must be an equality between two column attributes, or an `and` of such equalities'
        end

        return if from != to_arel_table && equalities.all? { |equality|
          from_attribute(equality).relation == from && to_attribute(equality).relation == to_arel_table
        }

        raise CustomErrors::FilterSettingsError,
          'Association `on` must join `from` to `to`'
      end

      def validate_columns!
        schema = schema_cache
        equalities.flat_map { |equality| [equality.left, equality.right] }.each do |attribute|
          next if schema.columns_hash(attribute.relation.name).key?(attribute.name.to_s)

          raise CustomErrors::FilterSettingsError,
            "Association column `#{attribute.relation.name}.#{attribute.name}` does not exist"
        end
      end

      def validate_associations!
        unless associations.is_a?(Array) && associations.all?(Association)
          raise CustomErrors::FilterSettingsError, 'Association `associations` must be an array of Associations'
        end

        return if associations.all? { |association| association.from == to_arel_table }

        raise CustomErrors::FilterSettingsError,
          "Each child association's `from` must match the parent's joined table"
      end

      def flatten_and(node)
        return [node] unless node.is_a?(Arel::Nodes::And)

        node.children.flat_map { |child| flatten_and(child) }
      end

      def from_attribute(equality)
        equality.left.relation == from ? equality.left : equality.right
      end

      def to_attribute(equality)
        equality.left.relation == from ? equality.right : equality.left
      end

      def column_equality?(node)
        node.is_a?(Arel::Nodes::Equality) &&
          node.left.is_a?(Arel::Attributes::Attribute) && node.right.is_a?(Arel::Attributes::Attribute)
      end

      # Only valid, unconditional constraints prove to-one arity. A unique key proves it when
      # the join constrains every column of the key, e.g. a composite key joined on all its columns.
      # Expression indexes have no column list, so they never prove it.
      def unique_key?(schema, table_name, columns)
        keys = [Array(schema.primary_keys(table_name))] + schema.indexes(table_name).filter_map { |index|
          index.columns if index.valid? && index.unique && index.where.nil? && index.columns.is_a?(Array)
        }

        keys.any? { |key| key.any? && (key - columns).empty? }
      end
    }
  end
end
