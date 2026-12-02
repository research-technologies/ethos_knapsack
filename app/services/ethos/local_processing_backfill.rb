# frozen_string_literal: true

require 'strscan'

module Ethos
  # Re-applies Bulkrax::EthosLocalProcessing#add_local to ThesisOrDissertation works that were
  # imported while the knapsack's add_local was being shadowed by Bulkrax's empty one, so they
  # were saved without creator_search / contributor_search / funder_search etc.
  #
  #   Ethos::LocalProcessingBackfill.new(dry_run: true).run  # report only
  #   Ethos::LocalProcessingBackfill.new(dry_run: false).run # save + reindex
  class LocalProcessingBackfill
    # Gives us the knapsack's add_local without needing a Bulkrax entry.
    class Processor
      include Bulkrax::EthosLocalProcessing
      attr_accessor :parsed_metadata

      def initialize(parsed_metadata)
        @parsed_metadata = parsed_metadata
      end
    end

    # Candidate works: no creator_search or no contributor_search. Narrowed further in Ruby.
    SOLR_QUERY = 'has_model_ssim:ThesisOrDissertation AND ' \
                 '((*:* -creator_search_tesim:[* TO *]) OR (*:* -contributor_search_tesim:[* TO *]))'

    attr_reader :dry_run, :since, :out, :stats

    # @param dry_run [Boolean] when true nothing is saved
    # @param since [Date, nil] only consider works created on/after this date
    def initialize(dry_run: true, since: nil, out: $stdout)
      @dry_run = dry_run
      @since = since
      @out = out
      @stats = Hash.new(0)
    end

    def run
      candidate_ids.each do |id|
        process(Hyrax.query_service.find_by(id:))
      rescue StandardError => e
        stats[:errors] += 1
        out.puts "ERROR #{id}: #{e.class}: #{e.message}"
      end
      out.puts "#{dry_run ? '[DRY RUN] ' : ''}#{stats.sort.map { |k, v| "#{k}=#{v}" }.join(' ')}"
      stats
    end

    def candidate_ids
      fq = since ? ["system_create_dtsi:[#{since.to_date.beginning_of_day.utc.iso8601} TO *]"] : []
      ids = []
      start = 0
      loop do
        page = Hyrax::SolrService.get(SOLR_QUERY, fq:, fl: 'id', rows: 1000, start:, sort: 'id asc')['response']['docs']
        break if page.empty?
        ids.concat(page.map { |d| d['id'] })
        start += page.size
      end
      stats[:candidates] = ids.size
      ids
    end

    # @return [Hash] attribute => new value, for the attributes that need changing
    def changes_for(work)
      pm = processed_metadata(work)
      changes = name_search_changes(work, pm)
      if pm.key?('funder_search')
        changes[:funder] = pm['funder'].map(&:to_s)
        changes[:funder_search] = pm['funder_search'].compact
      end
      changes[:qualification_level] = pm['qualification_level'] if work.qualification_level.blank?
      %w[qualification_name ethos_access_rights].each do |field|
        changes[field.to_sym] = pm[field] if pm[field] && pm[field] != work.public_send(field)
      end
      changes
    end

    private

    # Rebuild the import-time parsed_metadata from the stored work and run add_local over it.
    def processed_metadata(work)
      pm = {
        'creator' => parse_all(work.creator).presence,
        'contributor' => parse_all(work.contributor).presence,
        'qualification_name' => work.qualification_name.presence,
        'ethos_access_rights' => work.ethos_access_rights.presence
      }.compact
      funders = parse_all(work.funder)
      # set_funder only understands the raw import shape (string name/award on the first funder)
      pm['funder'] = funders if work.funder_search.blank? && funders.first.is_a?(Hash) && !funders.first['funder_award'].is_a?(Array)
      Processor.new(pm).add_local
      pm
    end

    # Names with no given/family parts come out of add_local as " ", which isn't worth saving.
    def name_search_changes(work, pm)
      %w[creator_search contributor_search].each_with_object({}) do |field, changes|
        names = Array(pm[field]).reject(&:blank?)
        changes[field.to_sym] = names if work.public_send(field).blank? && names.present?
      end
    end

    def process(work)
      changes = changes_for(work)
      if changes.empty?
        stats[:unchanged] += 1
        return
      end

      out.puts "#{work.id} #{work.alternate_ids.map(&:to_s).join(',')}: #{changes.inspect}"
      stats[:updated] += 1
      return if dry_run

      changes.each { |attr, value| work.public_send("#{attr}=", value) }
      saved = Hyrax.persister.save(resource: work)
      Hyrax.index_adapter.save(resource: saved)
    end

    # Values are stored as Hash#inspect strings, sometimes with an OrderAlready "N~" prefix.
    def parse_all(values)
      Array(values).filter_map do |v|
        next v.to_h.stringify_keys if v.is_a?(Hash)
        next if v.blank?
        HashLiteralParser.parse(v.to_s.sub(/\A\d+~/, ''))
      end
    end

    # Safe (no eval) parser for the Hash#inspect strings we store: hashes, arrays, strings, nil.
    class HashLiteralParser
      def self.parse(str)
        new(str).parse
      end

      def initialize(str)
        @s = StringScanner.new(str)
      end

      def parse
        value = parse_value
        skip_ws
        raise ArgumentError, "unexpected trailing input at #{@s.pos}" unless @s.eos?
        value
      end

      private

      def parse_value
        skip_ws
        return parse_hash if @s.scan(/\{/)
        return parse_array if @s.scan(/\[/)
        return nil if @s.scan(/nil\b/)
        str = @s.scan(/"(?:[^"\\]|\\.)*"/)
        # inspect leaves UTF-8 characters unescaped but undump refuses non-ASCII, so escape them first
        return str.gsub(/[^\x00-\x7F]/) { |c| format('\\u{%x}', c.ord) }.undump if str
        raise ArgumentError, "unexpected input at #{@s.pos}: #{@s.rest[0, 20].inspect}"
      end

      def parse_hash
        hash = {}
        loop do
          skip_ws
          break if @s.scan(/\}/)
          key = parse_value
          skip_ws
          @s.scan(/=>/) || raise(ArgumentError, "expected => at #{@s.pos}")
          hash[key] = parse_value
          skip_ws
          @s.scan(/,/)
        end
        hash
      end

      def parse_array
        array = []
        loop do
          skip_ws
          break if @s.scan(/\]/)
          array << parse_value
          skip_ws
          @s.scan(/,/)
        end
        array
      end

      def skip_ws
        @s.skip(/\s*/)
      end
    end
  end
end
