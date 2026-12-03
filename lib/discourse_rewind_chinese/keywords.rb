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
    UPLOAD = %r{\A(?:upload://|(?:https?://[^/]+)?/(?:uploads|secure-uploads)/)}i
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
    Row = Struct.new(:original_word, :ndoc, :nentry)
    Tally = Struct.new(:posts, :occurrences, :forms)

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
            .to_h,
        )
      @min_posts = min_posts
      @tallies = {}
    end

    def add_post(cooked, title: nil)
      text = [title, clean_cooked(cooked)].compact.join(" ")
      words = text.gsub(URL_OR_EMAIL, " ").unicode_normalize(:nfkc).scan(TOKEN)
      words =
        words.flat_map do |word|
          if HAN.match?(word)
            require "cppjieba_rb" unless defined?(::CppjiebaRb)
            ::CppjiebaRb.segment(word, mode: :mix)
          else
            normalize_space(word)
          end
        end

      by_word = words.group_by { |word| word.downcase(:fold) }
      by_word.each do |key, forms|
        next unless key.length.between?(2, 40)
        next unless key.match?(/[\p{Han}\p{Latin}]/)
        next if @stop_words[key]

        tally = (@tallies[key] ||= Tally.new(0, 0, Hash.new(0)))
        tally.posts += 1
        tally.occurrences += [forms.length, MAX_OCCURRENCES_PER_POST].min
        forms.tally.each do |form, occurrences|
          tally.forms[form] += [occurrences, MAX_OCCURRENCES_PER_POST].min
        end
      end
    end

    def top(limit)
      @tallies
        .select { |_, tally| tally.posts >= @min_posts }
        .min_by(limit) { |key, tally| [-(tally.posts + tally.occurrences), -tally.posts, key] }
        .map do |_, tally|
          display_word = tally.forms.min_by { |form, count| [-count, form] }.first
          Row.new(display_word, tally.posts, tally.occurrences)
        end
    end

    private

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
