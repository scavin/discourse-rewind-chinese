# frozen_string_literal: true

module DiscourseRewindChinese
  module Corpus
    def self.key(year)
      "rewind-chinese:corpus:v1:#{year}"
    end

    def self.for_year(year)
      weights = Discourse.cache.read(key(year))
      return weights if weights

      if DiscourseRewind.rewind_period? &&
           year == DiscourseRewind.rewind_year &&
           Discourse.redis.set(
             "#{key(year)}:requested",
             "1",
             nx: true,
             ex: 15.minutes.to_i
           )
        Jobs.enqueue(:refresh_rewind_chinese_corpus)
      end
      {}
    end

    def self.build(year)
      posts =
        DiscourseRewind::Action::TopWords
          .publicly_visible_posts
          .where(posts: { created_at: Time.zone.local(year).all_year })
          .where("posts.user_id > 0")
      authors =
        posts
          .group("posts.user_id")
          .order(Arel.sql("COUNT(*) DESC, posts.user_id"))
          .limit(100)
          .count
      counts = Hash.new(0)
      authors.each_key do |author_id|
        words = Keywords.new(stop_words: "", min_posts: 1)
        posts
          .where(posts: { user_id: author_id })
          .reorder("posts.id DESC")
          .limit(100)
          .pluck(:cooked, Keywords::OWNED_TITLE)
          .each { |cooked, title| words.add_post(cooked, title: title) }
        words.terms.each { |key| counts[key] += 1 }
      end
      # Bound the advantage of unusual spellings and omit single-author vocabulary.
      counts
        .filter_map do |term, frequency|
          next if frequency < 2
          [
            term,
            [1.0 + Math.log((authors.size + 1.0) / (frequency + 1.0)), 3.0].min
          ]
        end
        .to_h
    end

    def self.refresh!(year)
      weights = build(year)
      Discourse.cache.write(key(year), weights, expires_in: 3.days)
    end
  end
end
