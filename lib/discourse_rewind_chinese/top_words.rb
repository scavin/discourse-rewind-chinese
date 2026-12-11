# frozen_string_literal: true

module DiscourseRewindChinese
  module TopWords
    def call
      @rewind_choices = nil
      result = super
      return result if @rewind_choices.blank?
      result.merge(
        rewind_candidates: @rewind_choices,
        rewind_year: date.begin.year
      )
    end

    private

    def word_query
      return super unless SiteSetting.discourse_rewind_chinese_enabled

      keywords =
        Keywords.new(
          stop_words: SiteSetting.discourse_rewind_chinese_stop_words,
          min_posts: SiteSetting.discourse_rewind_chinese_min_posts
        )
      posts =
        self.class.publicly_visible_posts.where(
          user_id: user.id,
          created_at: date
        )
      posts.in_batches(of: 200) do |batch|
        batch
          .pluck(:cooked, Keywords::OWNED_TITLE)
          .each { |cooked, title| keywords.add_post(cooked, title:) }
      end

      rows = keywords.top(60, weights: Corpus.for_year(date.begin.year))
      if rows.size > 3
        @rewind_choices =
          rows
            .drop(2)
            .map do |row|
              [row.original_word, row.ndoc + row.nentry, row.weight]
            end
      end
      rows.first(self.class::WORD_COUNT)
    end
  end
end
