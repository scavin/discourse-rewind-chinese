# frozen_string_literal: true

module DiscourseRewindChinese
  module Cache
    def self.expire!(username:, year:)
      unless /\A[1-9][0-9]{3}\z/.match?(year.to_s)
        raise ArgumentError, "REWIND_YEAR must be a four-digit year"
      end
      raise ArgumentError, "REWIND_USERNAME must be set" if username.to_s.strip.empty?

      report = ::DiscourseRewind::Action::TopWords
      fetch_reports = ::DiscourseRewind::FetchReports
      if fetch_reports::REPORTS.exclude?(report)
        raise "discourse-rewind-chinese: TopWords is missing from the Rewind report list"
      end

      user = ::User.find_by_username(username)
      raise ArgumentError, "Discourse user not found: #{username}" unless user

      key =
        "rewind:#{user.id}:#{year}:#{report.name.demodulize}:v#{fetch_reports::REWIND_REPORT_VERSION}"
      Discourse.cache.delete(key)
      key
    end
  end
end
