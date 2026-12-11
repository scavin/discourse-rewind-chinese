# frozen_string_literal: true

module Jobs
  class RefreshRewindChineseCorpus < ::Jobs::Scheduled
    every 1.day

    def execute(_args)
      unless SiteSetting.discourse_rewind_enabled &&
               SiteSetting.discourse_rewind_chinese_enabled
        return
      end
      return unless DiscourseRewind.rewind_period?
      DiscourseRewindChinese::Corpus.refresh!(DiscourseRewind.rewind_year)
    end
  end
end
