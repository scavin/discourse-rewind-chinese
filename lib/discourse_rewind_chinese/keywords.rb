# frozen_string_literal: true

require "nokogiri"

module DiscourseRewindChinese
  class Keywords
    NOISE_SELECTOR = <<~CSS.strip.freeze
      blockquote, aside.quote, .onebox, .inline-onebox, pre, code,
      .lightbox-wrapper, a.lightbox, a.attachment, a.mention, a.mention-group,
      .video-onebox, .audio-onebox, .spoiler-placeholder,
      discourse-placeholder, img, picture, svg, audio, video, iframe, source, script, style
    CSS
    SEPARATOR_SELECTOR =
      "address, article, aside, br, div, dd, dt, figcaption, figure, h1, h2, h3, h4, h5, h6, " \
        "hr, li, p, section, summary, td, th"
    UPLOAD =
      %r{\A(?:upload://|(?:https?://[^/]+)?/(?:uploads|secure-uploads)/)}i
    URL_OR_EMAIL =
      %r{(?:https?://|ftp://|upload://|www\.)[^\s<>"，。！？；、]+|[\p{Latin}\d._%+\-]+@[\p{Latin}\d.\-]+\.[\p{Latin}]{2,}}i

    # Split Han runs separately so Jieba cannot split alphanumeric terms such as 7-Zip.
    TOKEN =
      /
      \p{Han}+
      | (?<![\p{Latin}\d]) (?:Windows|RTX|GTX) [\p{Zs}]+ \d+[\p{Latin}]* (?![\p{Latin}\d])
      | \.NET (?![\p{Latin}\d])
      | (?:C\+\+|[CF]\#) (?![\p{Latin}\d])
      | [\p{Latin}\d]+ (?:[._\-][\p{Latin}\d]+)*
    /ix
    HAN = /\A\p{Han}+\z/
    TECHNICAL_PHRASES = %w[
      自托管
      自託管
      全文搜索
      全文搜尋
      本地模型
      本機模型
      向量搜索
      向量搜尋
      自动化
      自動化
      磁力链接
      磁力連結
    ].freeze
    TECHNICAL_PHRASE = /(#{Regexp.union(TECHNICAL_PHRASES)})/
    TECHNICAL_FORM =
      /\A(?:[A-Z]{2,}|[[:alnum:]]*[a-z][A-Z][[:alnum:]]*|[[:alnum:].+#_-]*[0-9][[:alnum:].+#_ -]*|\.NET|C\+\+|[CF]#)\z/
    BUILTIN_STOP_WORDS =
      %w[
        一个
        一個
        一些
        一下
        一点
        一點
        一直
        一样
        一樣
        一起
        不会
        不會
        不过
        不過
        不是
        不能
        不用
        不要
        不知道
        为什么
        為什麼
        也许
        也許
        以及
        什么
        什麼
        他们
        他們
        以后
        以後
        以前
        其他
        其它
        其实
        其實
        只是
        只要
        可以
        可能
        各位
        因为
        因為
        如果
        如何
        已经
        已經
        应该
        應該
        当时
        當時
        怎么
        怎麼
        怎么样
        怎麼樣
        感觉
        感覺
        我们
        我們
        所以
        时候
        時候
        有点
        有點
        有些
        没有
        沒有
        看到
        知道
        觉得
        覺得
        还是
        還是
        这个
        這個
        这些
        這些
        这样
        這樣
        这里
        這裡
        这是
        這是
        那个
        那個
        那些
        那样
        那樣
        那么
        那麼
        那里
        那裡
        谢谢
        謝謝
        哈哈
        然后
        然後
        目前
        现在
        現在
        一般
        这么
        這麼
        就是
        对于
        對於
        比如
        比较
        比較
        需要
        大家
        至于
        或许
        或者说
        比方说
        明显
        包括
        来自
        获取
        这点
        如下
        由于
        要是
        这类
        玩意
        麻烦
        彻底
        继续
        记得
        本帖
        经常
        本身
        真的
        真正
        不如
        使用
        链接
        連結
        支持
        直接
        原始
        用户
        用戶
        问题
        問題
        工具
        功能
        版本
        文件
        通过
        通過
        发布
        發布
        软件
        軟件
        軟體
        a
        an
        and
        are
        as
        at
        be
        been
        being
        but
        by
        can
        could
        did
        do
        does
        for
        from
        had
        has
        have
        how
        if
        in
        is
        it
        its
        may
        me
        more
        my
        no
        not
        of
        on
        or
        our
        she
        so
        than
        that
        the
        their
        them
        then
        there
        these
        they
        this
        those
        to
        up
        want
        was
        we
        were
        what
        when
        where
        which
        who
        will
        with
        would
        you
        your
      ].to_h { |word| [word, true] }.freeze

    MAX_OCCURRENCES_PER_POST = 3
    OWNED_TITLE =
      Arel.sql(
        "CASE WHEN topics.user_id = posts.user_id AND posts.post_number = 1 THEN topics.title END"
      )
    Row = Struct.new(:original_word, :ndoc, :nentry, :weight)
    Tally = Struct.new(:posts, :occurrences, :forms, :titles, :technical)

    def initialize(stop_words:, min_posts:)
      @stop_words =
        BUILTIN_STOP_WORDS.merge(
          stop_words
            .to_s
            .unicode_normalize(:nfkc)
            .split(/[|,、;\r\n]+/)
            .filter_map do |term|
              normalized = normalize_space(term).downcase(:fold)
              [normalized, true] unless normalized.empty?
            end
            .to_h
        )
      @min_posts = min_posts
      @tallies = {}
    end

    def add_post(cooked, title: nil)
      title_words = tokenize(title.to_s)
      title_keys = title_words.to_h { |word| [word.downcase(:fold), true] }
      words = title_words + tokenize(clean_cooked(cooked))
      by_word = words.group_by { |word| word.downcase(:fold) }
      by_word.each do |key, forms|
        next unless key.length.between?(2, 40)
        next unless key.match?(/[\p{Han}\p{Latin}]/)
        next if @stop_words[key]

        tally = (@tallies[key] ||= Tally.new(0, 0, Hash.new(0), 0, false))
        tally.posts += 1
        tally.titles += 1 if title_keys[key]
        tally.technical ||=
          forms.any? do |form|
            form.match?(TECHNICAL_FORM) || TECHNICAL_PHRASES.include?(form)
          end
        tally.occurrences += [forms.length, MAX_OCCURRENCES_PER_POST].min
        forms.tally.each do |form, occurrences|
          tally.forms[form] += [occurrences, MAX_OCCURRENCES_PER_POST].min
        end
      end
    end

    def terms
      @tallies.keys
    end

    def top(limit, weights: {})
      eligible = @tallies.select { |_, tally| tally.posts >= @min_posts }
      frequent =
        eligible.min_by([limit, 2].min) do |key, tally|
          [-(tally.posts + tally.occurrences), -tally.posts, key]
        end
      frequent.each { |key, _| eligible.delete(key) }
      candidates =
        eligible.map do |key, tally|
          idf = weights.empty? ? 1.0 : weights.fetch(key, 3.0)
          score = (tally.posts + tally.occurrences) * idf
          if tally.technical
            score *= 1.5
          elsif HAN.match?(key)
            part = CppjiebaRb.segment_tag(key)[key].to_s
            score *= 1.25 if part.start_with?("n")
            score *= 0.45 if %w[c d p r u y].include?(part)
          end
          score *= 1.0 + 0.5 * tally.titles / tally.posts
          [key, tally, score]
        end
      distinctive =
        candidates.min_by(limit - frequent.size) do |key, tally, score|
          [-score, -tally.posts, key]
        end
      (frequent + distinctive).map do |_, tally, weight|
        display = tally.forms.min_by { |form, count| [-count, form] }.first
        Row.new(display, tally.posts, tally.occurrences, weight)
      end
    end

    private

    def tokenize(text)
      text
        .gsub(URL_OR_EMAIL, " ")
        .unicode_normalize(:nfkc)
        .scan(TOKEN)
        .flat_map do |word|
          if HAN.match?(word)
            require "cppjieba_rb" unless defined?(::CppjiebaRb)
            word
              .split(TECHNICAL_PHRASE)
              .reject(&:empty?)
              .flat_map do |part|
                if TECHNICAL_PHRASES.include?(part)
                  [part]
                else
                  ::CppjiebaRb.segment(part, mode: :mix)
                end
              end
          else
            normalize_space(word)
          end
        end
    end

    def normalize_space(text)
      text.gsub(/[[:space:]]+/, " ").strip
    end

    def clean_cooked(cooked)
      return "" if cooked.nil? || cooked.empty?

      doc = Nokogiri::HTML5.fragment(cooked)
      doc.css(NOISE_SELECTOR).reverse_each { |node| node.replace(" ") }
      doc
        .css("a[href]")
        .each do |link|
          href = link["href"]
          label = link.text.strip
          if UPLOAD.match?(href) || label == href ||
               label == href.sub(%r{\Ahttps?://}i, "").delete_suffix("/")
            link.replace(" ")
          end
        end
      doc
        .css(SEPARATOR_SELECTOR)
        .each do |node|
          node.add_previous_sibling(doc.document.create_text_node(" "))
          node.add_next_sibling(doc.document.create_text_node(" "))
        end
      doc.text
    end
  end
end
