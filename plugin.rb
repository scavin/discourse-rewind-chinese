# frozen_string_literal: true

# name: discourse-rewind-chinese
# about: Chinese and mixed-language keywords for Discourse Rewind
# version: 0.2.1

enabled_site_setting :discourse_rewind_chinese_enabled

require_relative "lib/discourse_rewind_chinese/keywords"
require_relative "lib/discourse_rewind_chinese/top_words"
require_relative "lib/discourse_rewind_chinese/cache"

require_relative "lib/discourse_rewind_chinese/corpus"
require_relative "lib/discourse_rewind_chinese/interests"

after_initialize do
  reloadable_patch do
    report = ::DiscourseRewind::Action::TopWords if defined?(
      ::DiscourseRewind::Action::TopWords
    )
    if report&.private_method_defined?(:word_query) &&
         report.respond_to?(:publicly_visible_posts) &&
         report.const_defined?(:WORD_COUNT, false)
      report.prepend(::DiscourseRewindChinese::TopWords)
      report.singleton_class.prepend(::DiscourseRewindChinese::Interests)
      require_relative "lib/discourse_rewind_chinese/refresh_corpus"
    elsif SiteSetting.discourse_rewind_chinese_enabled
      Rails.logger.warn(
        "discourse-rewind-chinese: compatible Rewind TopWords interface not found"
      )
    end
  end
end
