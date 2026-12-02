# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Ethos::LocalProcessingBackfill do
  subject(:backfill) { described_class.new(dry_run: true, out: StringIO.new) }

  let(:work_class) do
    Struct.new(:creator, :creator_search, :contributor, :contributor_search, :funder, :funder_search,
               :qualification_name, :qualification_level, :ethos_access_rights, keyword_init: true)
  end

  describe described_class::HashLiteralParser do
    it 'parses Hash#inspect strings without eval' do
      str = { 'a' => 'x "q" \\ y', 'b' => nil, 'c' => ['1', '2'] }.to_s
      expect(described_class.parse(str)).to eq('a' => 'x "q" \\ y', 'b' => nil, 'c' => ['1', '2'])
    end

    it 'copes with the Ruby 3.4 inspect style' do
      expect(described_class.parse('{"a" => "b"}')).to eq('a' => 'b')
    end

    it 'copes with non-ASCII characters' do
      expect(described_class.parse({ 'a' => 'Zoë 中 "q"' }.to_s)).to eq('a' => 'Zoë 中 "q"')
    end

    it 'refuses anything that is not plain data' do
      expect { described_class.parse('{"a"=>`rm -rf /`}') }.to raise_error(ArgumentError)
    end
  end

  describe '#changes_for' do
    context 'with a work imported while add_local was shadowed' do
      let(:work) do
        work_class.new(
          creator: ['0~' + { 'creator_family_name' => 'Wang', 'creator_given_name' => 'Julian', 'creator_position' => '0' }.to_s],
          creator_search: [],
          contributor: [{ 'contributor_family_name' => 'Lovelace', 'contributor_given_name' => 'Ada' }.to_s],
          contributor_search: [],
          funder: [{ 'funder_name' => 'EPSRC ; AHRC', 'funder_award' => 'EP/1 ; AH/2' }.to_s],
          funder_search: [],
          qualification_name: 'Thesis (Ph.D.)',
          qualification_level: nil,
          ethos_access_rights: 'OPEN'
        )
      end

      it 'computes the fields add_local would have set' do
        expect(backfill.changes_for(work)).to eq(
          creator_search: ['Julian Wang'],
          contributor_search: ['Ada Lovelace'],
          funder: [{ 'funder_name' => 'EPSRC', 'funder_award' => ['EP/1'] }.to_s,
                   { 'funder_name' => 'AHRC', 'funder_award' => ['AH/2'] }.to_s],
          funder_search: ['EPSRC', 'AHRC'],
          qualification_level: 'Doctoral',
          qualification_name: 'PhD',
          ethos_access_rights: 'open'
        )
      end
    end

    context 'with names that have no given or family name' do
      let(:work) do
        work_class.new(
          creator: [{ 'creator_family_name' => '', 'creator_given_name' => nil }.to_s],
          creator_search: [],
          contributor: [{ 'contributor_family_name' => nil }.to_s,
                        { 'contributor_family_name' => 'Lovelace', 'contributor_given_name' => 'Ada' }.to_s],
          contributor_search: [],
          funder: [],
          funder_search: [],
          qualification_name: 'PhD',
          qualification_level: 'Doctoral',
          ethos_access_rights: 'open'
        )
      end

      it 'drops the blank names' do
        expect(backfill.changes_for(work)).to eq(contributor_search: ['Ada Lovelace'])
      end
    end

    context 'with a work that is already correct' do
      let(:work) do
        work_class.new(
          creator: [{ 'creator_family_name' => 'Wang', 'creator_given_name' => 'Julian' }.to_s],
          creator_search: ['Julian Wang'],
          contributor: [],
          contributor_search: [],
          funder: [{ 'funder_name' => 'EPSRC', 'funder_award' => ['EP/1'] }.to_s],
          funder_search: ['EPSRC'],
          qualification_name: 'PhD',
          qualification_level: 'Doctoral',
          ethos_access_rights: 'open'
        )
      end

      it 'changes nothing' do
        expect(backfill.changes_for(work)).to eq({})
      end
    end
  end
end
