# frozen_string_literal: true

RSpec.describe DiscourseRewindChinese::Keywords do
  def keywords(stop_words: "", min_posts: 1)
    described_class.new(stop_words:, min_posts:)
  end

  it "discards media metadata, quoted content, code, autopreviews and bare links" do
    result = keywords
    result.add_post(<<~HTML)
      <p>自動化 <img alt="image noiseimage" src="/uploads/noisehash.png">
      <a class="attachment" href="upload://hash">noisefile.pdf</a>
      <a href="/secure-uploads/hash">noiseprivate.pdf</a>
      <a href="https://example.net/path">文档</a>
      <a href="https://example.net/path">https://example.net/path</a>
      https://noisesite.test/noisepath，GitHub
      <code>noisecode</code><a class="mention">@noisename</a></p>
      <aside class="quote"><blockquote>noisequote</blockquote></aside>
      <pre><code>noisefence</code></pre>
      <aside class="onebox"><div>noiseonebox</div></aside>
      <a class="inline-onebox" href="https://example.net">noiseinline</a>
      <div class="lightbox-wrapper"><img src="/uploads/noise.png"><div>noiselightbox</div></div>
      <p><span>Dock</span><b>er</b></p><p>NAS<br>AI</p>
    HTML

    expect(result.top(20).map(&:original_word)).to contain_exactly(
      "AI",
      "Docker",
      "GitHub",
      "NAS",
      "文档",
      "自動化"
    )
  end

  it "aggregates mixed-language terms across case and full-width variants" do
    result = keywords(min_posts: 2)
    result.add_post("<p>ＡＩ ai NAS nas RTX 3090 RTX 3090 C++ C++</p>")
    result.add_post(
      "<p>AI NAS RTX　3090 C++ Windows 11 Windows 11 7-Zip 7-Zip</p>"
    )
    result.add_post("<p>windows 11 7-zip 1234</p>")

    expect(result.top(10).map(&:original_word)).to contain_exactly(
      "AI",
      "NAS",
      "RTX 3090",
      "C++",
      "Windows 11",
      "7-Zip"
    )
    expect(
      result.top(10).find { |row| row.original_word == "AI" }
    ).to have_attributes(ndoc: 2, nentry: 0)
  end

  it "filters built-in and custom whole terms and normalizes multiword entries" do
    result = keywords(stop_words: "ＤＯＣＫＥＲ|自动化，Windows   11\r\nPython")
    result.add_post(
      "<p>这是 我們 thanks the docker Dockerfile 自动化 Windows 11 Python NAS</p>"
    )

    expect(result.top(20).map(&:original_word)).to contain_exactly(
      "thanks",
      "Dockerfile",
      "NAS"
    )
  end

  it "rewards reuse across posts, ignores repetition and breaks ties deterministically" do
    result = keywords
    result.add_post("<p>#{"echo " * 100}alpha beta</p>")
    result.add_post("<p>alpha beta</p>")

    expect(result.top(2).map(&:original_word)).to eq(%w[alpha beta])
    expect(result.top(3).last).to have_attributes(
      original_word: "echo",
      ndoc: 1,
      nentry: 0
    )
  end

  it "counts the title and body together, and a separate reply once more" do
    result = keywords
    result.add_post("AI ai ＡＩ AI", title: "AI")
    result.add_post("AI AI")
    expect(result.top(5).sole).to have_attributes(ndoc: 2, nentry: 0)
  end

  it "ranks specific terms from titles and skips generic nouns" do
    result = keywords(min_posts: 2)
    result.add_post("<p>用户使用工具解决问题，浏览记录。</p>", title: "GitHub自托管与全文搜索")
    result.add_post("<p>原始链接直接支持用户，浏览记录。</p>", title: "GitHub自托管与全文搜索")

    expect(result.top(3).map(&:original_word)).to eq(%w[GitHub 全文搜索 自托管])
    expect(result.top(10).map(&:original_word)).to contain_exactly(
      "GitHub",
      "全文搜索",
      "自托管",
      "浏览",
      "记录"
    )
    expect(result.top(3).first).to have_attributes(ndoc: 2, nentry: 0)
  end

  it "accepts a topic title and handles empty cooked content" do
    result = keywords
    result.add_post(nil)
    result.add_post("", title: "Node.js .NET C# GPT-4")

    expect(result.top(10).map(&:original_word)).to contain_exactly(
      ".NET",
      "C#",
      "GPT-4",
      "Node.js"
    )
  end

  it "preserves two frequent words and promotes less common terms without changing their counts" do
    result = keywords
    result.add_post("alpha alpha alpha beta beta common common uncommon")
    result.add_post("alpha beta common")
    result.add_post("alpha beta")
    rows = result.top(4, weights: { "common" => 1.0, "uncommon" => 3.0 })
    expect(rows.map(&:original_word)).to eq(%w[alpha beta uncommon common])
    expect(rows.third).to have_attributes(ndoc: 1, nentry: 0)
  end
end
