# frozen_string_literal: true

module DiscourseRewindChinese
  module Interests
    def self.tags_for(user, date)
      report = DiscourseRewind::Action::TopWords
      likes =
        PostAction.active.where(
          user: user,
          created_at: date,
          post_action_type_id: PostActionType.types[:like]
        )
      bookmarks = Bookmark.where(user: user, created_at: date)
      public_posts = report.publicly_visible_posts
      interacted_posts =
        public_posts.where(posts: { id: likes.select(:post_id) }).or(
          public_posts.where(
            posts: {
              id:
                bookmarks.where(bookmarkable_type: "Post").select(
                  :bookmarkable_id
                )
            }
          )
        )
      topics = report.publicly_visible_topics
      topics
        .where(id: interacted_posts.select("posts.topic_id"))
        .or(
          topics.where(
            id:
              bookmarks.where(bookmarkable_type: "Topic").select(
                :bookmarkable_id
              )
          )
        )
        .joins(:tags)
        .where(tags: { id: Tag.visible(Guardian.new).select(:id) })
        .group("tags.name")
        .count("DISTINCT topics.id")
        .transform_keys { |tag| tag.unicode_normalize(:nfkc).downcase(:fold) }
    end

    def filter_for_viewer(report, guardian:, for_user:)
      result = super
      pool = result[:rewind_candidates]
      return result unless pool
      public_result = result.except(:rewind_candidates, :rewind_year)
      unless guardian.is_me?(for_user) &&
               SiteSetting.discourse_rewind_chinese_enabled
        return public_result
      end

      tags =
        Interests.tags_for(
          for_user,
          Time.zone.local(result[:rewind_year]).all_year
        )
      ranked =
        pool.sort_by.with_index do |(word, _score, weight), index|
          matches = tags.fetch(word.downcase(:fold), 0)
          [-(weight * (1.0 + [matches, 4].min * 0.25)), index]
        end
      entries =
        ranked
          .first(self::WORD_COUNT - 2)
          .map { |word, score, _| { word: word, score: score } }
      public_result.merge(data: public_result[:data].first(2) + entries)
    end
  end
end
