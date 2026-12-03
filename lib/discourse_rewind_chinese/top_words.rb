# frozen_string_literal: true

module DiscourseRewindChinese
  module TopWords
    private

    def word_query
      return super unless SiteSetting.discourse_rewind_chinese_enabled

      keywords =
        Keywords.new(
          stop_words: SiteSetting.discourse_rewind_chinese_stop_words,
          min_posts: SiteSetting.discourse_rewind_chinese_min_posts,
        )
      posts = self.class.publicly_visible_posts.where(user_id: user.id, created_at: date)
      owned_title = Arel.sql(<<~SQL)
        CASE WHEN topics.user_id = posts.user_id AND posts.post_number = 1 THEN topics.title END
      SQL

      posts.in_batches(of: 200) do |batch|
        batch.pluck(:cooked, owned_title).each { |cooked, title| keywords.add_post(cooked, title:) }
      end

      keywords.top(self.class::WORD_COUNT)
    end
  end
end
