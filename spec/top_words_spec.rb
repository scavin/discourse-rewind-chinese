# frozen_string_literal: true

RSpec.describe DiscourseRewind::Action::TopWords do
  fab!(:author) { Fabricate(:user, trust_level: TrustLevel[2]) }
  fab!(:other_author, :user)
  fab!(:default_topic) { Fabricate(:topic, user: other_author) }
  fab!(:private_category) { Fabricate(:category, read_restricted: true) }

  let(:date) { Time.zone.local(2026).all_year }
  let(:created_at) { Time.zone.local(2026, 11, 20) }

  before do
    SiteSetting.discourse_rewind_enabled = true
    SiteSetting.discourse_rewind_chinese_enabled = true
    SiteSetting.discourse_rewind_chinese_min_posts = 1
  end

  def create_post(raw, **attributes)
    Fabricate(
      :post,
      user: author,
      topic: default_topic,
      raw:,
      created_at:,
      **attributes
    )
  end

  it "runs the original card using real Markdown and native Chinese segmentation" do
    create_post(<<~MARKDOWN)
      自动化 NAS 自动化 NAS

      ![noiseimage](https://example.com/photo.png)
      [noisefile.pdf|attachment](upload://0123456789abcdef.pdf)

      > noisequote noisequote

      ```
      noisecode
      ```

      [GitHub](https://github.com/example/project) `noiseinline`
    MARKDOWN

    expect(described_class.call(user: author, date:)).to eq(
      data: [
        { word: "GitHub", score: 1 },
        { word: "NAS", score: 1 },
        { word: "自动化", score: 1 }
      ],
      identifier: "top-words"
    )
  end

  it "preserves the upstream user's year and public-post scope" do
    visible_topic =
      Fabricate(:topic, user: author, title: "Rust and what it is")
    other_topic =
      Fabricate(:topic, user: other_author, title: "OtherTitle and what it is")
    create_post("Docker Docker", topic: visible_topic, post_number: 1)
    create_post("Linux Linux", topic: other_topic, post_number: 2)
    create_post("OutsideYear", created_at: Time.zone.local(2025, 12, 31))
    create_post("OtherAuthor", user: other_author)
    create_post("HiddenPost").update_columns(hidden: true)
    create_post("DeletedPost").update_columns(deleted_at: created_at)
    create_post(
      "PrivateCategory",
      topic: Fabricate(:topic, category: private_category)
    )
    create_post("WhisperPost", post_type: Post.types[:whisper])
    Fabricate(
      :private_message_post,
      user: author,
      raw: "PrivateMessage",
      created_at:
    )

    expect(
      described_class.call(user: author, date:)[:data].pluck(:word)
    ).to contain_exactly("Docker", "Linux", "Rust")
  end

  it "preserves the original fake-data path and disabled behavior" do
    expect(described_class.call(user: author, date:)[:data]).to be_empty

    described_class.any_instance.stubs(:should_use_fake_data?).returns(true)
    expect(described_class.call(user: author, date:)).to eq(
      described_class::FakeData
    )
    described_class.any_instance.unstub(:should_use_fake_data?)

    SiteSetting.discourse_rewind_chinese_enabled = false
    SearchIndexer.enable
    post = create_post("Pumpkin Pumpkin")
    SearchIndexer.index(post, force: true)
    expect(
      described_class.call(user: author, date:)[:data].pluck(:word)
    ).to include("pumpkin")
  end

  it "expires only the selected Top Words cache and recomputes on the next fetch" do
    freeze_time Time.zone.local(2026, 12, 3)
    SiteSetting.discourse_rewind_chinese_min_posts = 2
    create_post("NAS Docker Linux")
    create_post("NAS Docker")

    fetch_reports = DiscourseRewind::FetchReports
    version = fetch_reports::REWIND_REPORT_VERSION
    reading_key = "rewind:#{author.id}:2026:ReadingTime:v#{version}"
    other_year_key = "rewind:#{author.id}:2025:TopWords:v#{version}"
    other_user_key = "rewind:#{other_author.id}:2026:TopWords:v#{version}"
    other_entries = [reading_key, other_year_key, other_user_key]
    other_entries.each do |key|
      Discourse.cache.write(key, { data: [1], identifier: "cached" })
    end

    fetch_words = -> do
      fetch_reports.call(guardian: author.guardian, params: {}).reports.first[
        :data
      ].pluck(:word)
    end

    expect(fetch_words.call).to eq(%w[Docker NAS])
    SiteSetting.discourse_rewind_chinese_stop_words = "docker"
    expect(fetch_words.call).to eq(%w[Docker NAS])
    expect(
      DiscourseRewindChinese::Cache.expire!(
        username: author.username,
        year: "2026"
      )
    ).to eq("rewind:#{author.id}:2026:TopWords:v#{version}")
    expect(fetch_words.call).to eq(["NAS"])
    expect(
      other_entries.map { |key| Discourse.cache.read(key)[:identifier] }
    ).to eq(%w[cached cached cached])
  end

  it "uses the viewer's own public interactions without exposing private preferences in the shared report" do
    freeze_time Time.zone.local(2026, 12, 3)
    create_post("alpha alpha alpha beta beta charlie delta echo foxtrot")
    tag = Fabricate(:tag, name: "foxtrot")
    first = Fabricate(:topic, tags: [tag])
    second = Fabricate(:topic, tags: [tag])
    liked = Fabricate(:post, topic: first, user: other_author)
    Fabricate(:like, post: liked, user: author)
    Fabricate(:bookmark, user: author, bookmarkable: liked)
    Fabricate(:bookmark, user: author, bookmarkable: second)
    secret = Fabricate(:topic, category: private_category, tags: [tag])
    Fabricate(:bookmark, user: author, bookmarkable: secret)
    Fabricate(
      :bookmark,
      user: author,
      bookmarkable: Fabricate(:topic, tags: [tag]),
      created_at: 2.years.ago
    )
    expect(DiscourseRewindChinese::Interests.tags_for(author, date)).to eq(
      "foxtrot" => 2
    )
    report = described_class.call(user: author, date:)
    owner =
      described_class.filter_for_viewer(
        report,
        guardian: author.guardian,
        for_user: author
      )
    shared =
      described_class.filter_for_viewer(
        report,
        guardian: other_author.guardian,
        for_user: author
      )
    expect(owner[:data].pluck(:word)).to eq(
      %w[alpha beta foxtrot charlie delta]
    )
    expect(shared[:data].pluck(:word)).to eq(%w[alpha beta charlie delta echo])
    expect(owner[:data].pluck(:score)).to eq([1] * 5)
    expect(shared[:data].pluck(:score)).to eq([1] * 5)
    expect(owner.keys).to contain_exactly(:data, :identifier)
    expect(shared.keys).to contain_exactly(:data, :identifier)
  end

  it "counts each public author once in yearly document frequencies" do
    create_post("corpusword corpusword exclusiveword")
    create_post("corpusword")
    Fabricate(
      :post,
      user: other_author,
      topic: default_topic,
      raw: "corpusword",
      created_at:
    )
    Fabricate(
      :post,
      user: other_author,
      raw: "exclusiveword",
      created_at: 1.year.before(created_at)
    )
    weights = DiscourseRewindChinese::Corpus.build(2026)
    expect(weights).to include("corpusword" => 1.0)
    expect(weights).not_to have_key("exclusiveword")
  end

  it "keeps interactions out of shared Rewind responses even after an owner cache hit" do
    freeze_time Time.zone.local(2026, 12, 3)
    author.user_option.update!(
      discourse_rewind_share_publicly: true,
      hide_profile: false
    )
    create_post("alpha alpha alpha beta beta charlie delta echo foxtrot")
    tag = Fabricate(:tag, name: "foxtrot")
    topic = Fabricate(:topic, tags: [tag])
    Fabricate(:bookmark, user: author, bookmarkable: topic)
    fetch =
      lambda do |viewer|
        DiscourseRewind::FetchReports
          .call(
            guardian: viewer.guardian,
            params: {
              for_user_username: author.username
            }
          )
          .reports
          .first
      end
    owner = fetch.call(author)
    shared = fetch.call(other_author)
    expect(owner.fetch(:data).pluck(:word)).to eq(
      %w[alpha beta foxtrot charlie delta]
    )
    expect(shared.fetch(:data).pluck(:word)).to eq(
      %w[alpha beta charlie delta echo]
    )
    expect(shared.keys).to contain_exactly(:identifier, :data)
  end

  it "builds the annual background corpus and reuses its cached weights" do
    freeze_time Time.zone.local(2026, 12, 3)
    create_post("commonterm uncommonterm")
    Fabricate(
      :post,
      user: other_author,
      topic: default_topic,
      raw: "commonterm",
      created_at:
    )
    Jobs::RefreshRewindChineseCorpus.new.execute({})
    weights = DiscourseRewindChinese::Corpus.for_year(2026)
    expect(weights).to include("commonterm" => 1.0)
    expect(weights).not_to have_key("uncommonterm")
  ensure
    Discourse.cache.delete(DiscourseRewindChinese::Corpus.key(2026))
  end
end
