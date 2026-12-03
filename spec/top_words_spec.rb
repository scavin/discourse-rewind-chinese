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
    Fabricate(:post, user: author, topic: default_topic, raw:, created_at:, **attributes)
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
      data: [{ word: "NAS", score: 3 }, { word: "自动化", score: 3 }, { word: "GitHub", score: 2 }],
      identifier: "top-words",
    )
  end

  it "preserves the upstream user's year and public-post scope" do
    visible_topic = Fabricate(:topic, user: author, title: "Rust and what it is")
    other_topic = Fabricate(:topic, user: other_author, title: "OtherTitle and what it is")
    create_post("Docker Docker", topic: visible_topic, post_number: 1)
    create_post("Linux Linux", topic: other_topic, post_number: 2)
    create_post("OutsideYear", created_at: Time.zone.local(2025, 12, 31))
    create_post("OtherAuthor", user: other_author)
    create_post("HiddenPost").update_columns(hidden: true)
    create_post("DeletedPost").update_columns(deleted_at: created_at)
    create_post("PrivateCategory", topic: Fabricate(:topic, category: private_category))
    create_post("WhisperPost", post_type: Post.types[:whisper])
    Fabricate(:private_message_post, user: author, raw: "PrivateMessage", created_at:)

    expect(described_class.call(user: author, date:)[:data].pluck(:word)).to contain_exactly(
      "Docker",
      "Linux",
      "Rust",
    )
  end

  it "preserves the original fake-data path and disabled behavior" do
    expect(described_class.call(user: author, date:)[:data]).to be_empty

    described_class.any_instance.stubs(:should_use_fake_data?).returns(true)
    expect(described_class.call(user: author, date:)).to eq(described_class::FakeData)
    described_class.any_instance.unstub(:should_use_fake_data?)

    SiteSetting.discourse_rewind_chinese_enabled = false
    SearchIndexer.enable
    post = create_post("Pumpkin Pumpkin")
    SearchIndexer.index(post, force: true)
    expect(described_class.call(user: author, date:)[:data].pluck(:word)).to include("pumpkin")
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
    other_entries.each { |key| Discourse.cache.write(key, { data: [1], identifier: "cached" }) }

    fetch_words = -> do
      fetch_reports.call(guardian: author.guardian, params: {}).reports.first[:data].pluck(:word)
    end

    expect(fetch_words.call).to eq(%w[Docker NAS])
    SiteSetting.discourse_rewind_chinese_stop_words = "docker"
    expect(fetch_words.call).to eq(%w[Docker NAS])
    expect(DiscourseRewindChinese::Cache.expire!(username: author.username, year: "2026")).to eq(
      "rewind:#{author.id}:2026:TopWords:v#{version}",
    )
    expect(fetch_words.call).to eq(["NAS"])
    expect(other_entries.map { |key| Discourse.cache.read(key)[:identifier] }).to eq(
      %w[cached cached cached],
    )
  end
end
