# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Bulkrax::EthosLocalProcessing do
  # Bulkrax ships its own (empty) Bulkrax::HasLocalProcessing#add_local. A knapsack file at the
  # same constant path is shadowed by the gem's copy and silently ignored, so make sure ours is
  # the one the UKETD entry actually runs.
  it 'provides the add_local used by Bulkrax::XmlEtdDcEntry' do
    expect(Bulkrax::XmlEtdDcEntry.instance_method(:add_local).owner).to eq(described_class)
  end

  describe '#add_local' do
    subject(:entry) { Bulkrax::XmlEtdDcEntry.new(parsed_metadata:) }

    let(:parsed_metadata) do
      {
        'creator' => [
          { 'creator_given_name' => 'Julian', 'creator_family_name' => 'Wang', 'creator_orcid' => '0000-0001-2345-6789' }
        ],
        'contributor' => [
          { 'contributor_given_name' => 'Ada', 'contributor_family_name' => 'Lovelace', 'contributor_role' => 'Supervisor' },
          { 'contributor_given_name' => 'Alan', 'contributor_family_name' => 'Turing', 'contributor_role' => 'Examiner' }
        ],
        'funder' => [{ 'funder_name' => 'EPSRC ; AHRC', 'funder_award' => 'EP/1 ; AH/2' }],
        'qualification_name' => 'Thesis (Ph.D.)',
        'ethos_access_rights' => 'OPEN'
      }
    end

    before { entry.add_local }

    it 'sets creator_search and contributor_search as "given family" strings' do
      expect(entry.parsed_metadata['creator_search']).to eq(['Julian Wang'])
      expect(entry.parsed_metadata['contributor_search']).to eq(['Ada Lovelace', 'Alan Turing'])
    end

    it 'flattens the compound name fields' do
      expect(entry.parsed_metadata).to include(
        'creator_given_name' => ['Julian'],
        'creator_family_name' => ['Wang'],
        'creator_orcid' => ['0000-0001-2345-6789'],
        'contributor_role' => ['Supervisor', 'Examiner'],
        'contributor_family_name' => ['Lovelace', 'Turing']
      )
    end

    it 'splits funders and awards and sets funder_search' do
      expect(entry.parsed_metadata['funder']).to eq(
        [{ 'funder_name' => 'EPSRC', 'funder_award' => ['EP/1'] },
         { 'funder_name' => 'AHRC', 'funder_award' => ['AH/2'] }]
      )
      expect(entry.parsed_metadata['funder_search']).to eq(['EPSRC', 'AHRC'])
    end

    it 'normalises the qualification and access rights fields' do
      expect(entry.parsed_metadata).to include(
        'qualification_name' => 'PhD',
        'qualification_level' => 'Doctoral',
        'ethos_access_rights' => 'open'
      )
    end
  end
end
