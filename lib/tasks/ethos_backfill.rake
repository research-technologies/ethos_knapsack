# frozen_string_literal: true

namespace :ethos do
  desc <<~DESC
    Backfill creator_search/contributor_search/funder_search etc. on works imported while
    Bulkrax::EthosLocalProcessing#add_local was not running. Dry run unless DRY_RUN=false.
      TENANT=<cname>   limit to one tenant (default: all tenants)
      SINCE=YYYY-MM-DD only works created on/after this date
  DESC
  task backfill_local_processing: :environment do
    dry_run = ENV.fetch('DRY_RUN', 'true') != 'false'
    since = ENV['SINCE'].present? ? Date.parse(ENV['SINCE']) : nil
    cnames = ENV['TENANT'].present? ? [ENV['TENANT']] : Account.all.map(&:cname)

    cnames.each do |cname|
      AccountElevator.switch!(cname)
      puts "== #{cname}#{dry_run ? ' (dry run)' : ''}"
      Ethos::LocalProcessingBackfill.new(dry_run:, since:).run
    end
  end
end
