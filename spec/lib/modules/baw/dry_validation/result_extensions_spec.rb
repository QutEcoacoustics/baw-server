# frozen_string_literal: true

describe Baw::DryValidation::ResultExtensions do
  let(:contract) {
    Class.new(Dry::Validation::Contract) do
      params do
        required(:items).array(:hash) do
          required(:title).filled(:string)
        end
      end

      rule(:items) do
        base.failure('is not acceptable') if value.empty?
      end
    end
  }

  it 'adds errors keyed by the full dotted path from the attribute' do
    errors = ActiveModel::Errors.new(Export.new)

    contract.new.call(items: [{}]).to_rails_errors(errors, :export_options)

    expect(errors.messages).to eq(
      'export_options.items.0.title': ['is missing']
    )
  end

  it 'adds errors without a path to the attribute' do
    errors = ActiveModel::Errors.new(Export.new)

    contract.new.call(items: []).to_rails_errors(errors, :export_options)

    expect(errors.messages).to eq(export_options: ['is not acceptable'])
  end
end
