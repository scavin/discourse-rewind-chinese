# discourse-rewind-chinese

为 Discourse Rewind 的年度热词卡片增加中文分词和中英混排关键词支持。安装后在测试站启用 `discourse_rewind_chinese_enabled` 即可试用。

## 安装

兼容性基准为 Discourse `2026.12.0-latest` 的提交 [`6181d443`](https://github.com/discourse/discourse/commit/6181d443c9532b9719a97b52d45d461d05fd52b2)，使用主仓库随附的 `discourse-rewind`。插件接入上游内部的 `TopWords#word_query`，升级 Discourse 后请跑下方测试确认接口。

- **源码开发环境**。将解压所得的 `discourse-rewind-chinese` 目录放入 Discourse 源码的 `plugins/` 下，确认路径为 `plugins/discourse-rewind-chinese/plugin.rb`，再重启 Discourse。
- **自托管 Docker 测试站**。把解压目录中的内容放到容器可访问的 Git 仓库，按现有插件的写法在 `containers/app.yml` 的 `hooks.after_code` 添加 `git clone <仓库地址> discourse-rewind-chinese`，然后执行 `./launcher rebuild app`。`app` 使用你的测试站容器名。[Discourse 官方安装说明](https://meta.discourse.org/t/install-plugins-on-a-self-hosted-site/19157)
- 在后台站点设置开启原生 `discourse_rewind_enabled` 和本插件的 `discourse_rewind_chinese_enabled`。测试站验证时也要满足原生 Rewind 的展示条件。

## 设置与算法

| 后台设置 | 默认值 | 作用 |
| --- | --- | --- |
| `discourse_rewind_chinese_enabled` | 关闭 | 由管理员开启，对本站热词卡片生效 |
| `discourse_rewind_chinese_stop_words` | 空 | 每项一个词条，如 `下载`、`Docker`、`Windows 11`。按分词后的完整词条匹配，忽略大小写，统一全角和半角 |
| `discourse_rewind_chinese_min_posts` | 2 | 每个词至少出现于几篇不同帖子。帖子较少的站点可设为 1 |

- 复用上游公开帖子、作者和年份的筛选，以及本人首帖对应的话题标题。充分利用已渲染正文，滤除图片及灯箱元数据、附件、引用、代码、自动链接预览和裸链接，保留作者写的普通链接文字。
- 使用 Discourse 搜索随附的 `CppjiebaRb`（`mode: :mix`）处理连续汉字，使用插件内置的简繁中文和常见英文停用词。拉丁词会单独提取并合并大小写，支持 `AI`、`NAS`、`GitHub`、`7-Zip`、`GPT-4`、`C++`、`RTX 3090` 和 `Windows 11` 等。带空格的型号按命名规则识别。
- 同一个词在一篇帖子中只计一次，标题和首帖正文合并计算，每条回复独立计算。卡片数字表示提到该词的公开帖子数。前两个位置按帖子数排序，其余三个位置以帖子数乘以逆文档频率为基础，适度提高技术词、名词和本人标题用词的权重，降低部分口语虚词的权重。
- 每天由后台任务读取当年公开发帖最多的 100 位作者，每人最多取最近 100 篇公开帖子。按使用该词的作者人数计算逆文档频率，权重上限为 3。缓存只保存至少两人用过的词及其权重。首次访问会触发后台计算，统计完成前先按个人发帖和词性排序。
- 本人查看时，从个人公开发帖中挑选特色词，匹配当年点赞和收藏的公开话题标签。每多一个匹配话题，排序权重提高 25%，最多翻倍。同一话题多次互动只计一次。分享页只采用公开发帖排序。没有达到最低发帖门槛的词不会因收藏而入榜。
- 在应用环境运行 `DiscourseRewindChinese::Corpus.refresh!(DiscourseRewind.rewind_year)` 可提前生成年度权重。生成权重后，已有卡片按原定期限过期。

## 让旧热词重算

Rewind 在生产环境按用户、年份、卡片缓存 3 天，在开发环境缓存 10 秒。安装、升级排序规则、启停或修改停用词后，可以等缓存自然过期。也可在正确站点的 Discourse 应用环境中，从应用根目录执行以下命令，替换用户名和年份。多站点实例须先选中目标租户。

```sh
RAILS_ENV=production REWIND_USERNAME=alice REWIND_YEAR=2026 bundle exec rails runner '
  puts DiscourseRewindChinese::Cache.expire!(
    username: ENV.fetch("REWIND_USERNAME"), year: ENV.fetch("REWIND_YEAR")
  )
'
```

命令打印处理的缓存键，可重复执行。用户下次请求该年度回顾时，服务端会重算热词。原生 Rewind 在生产环境的开放月份为 12 月和 1 月，其中 1 月显示上一年。已打开回顾页面的用户需重新加载页面。要切回原生算法，关闭插件设置后可用相同命令刷新热词，之后再按安装方式移除插件。

[上游 TopWords](https://github.com/discourse/discourse/blob/6181d443c9532b9719a97b52d45d461d05fd52b2/plugins/discourse-rewind/app/services/discourse_rewind/action/top_words.rb) · [上游公开帖子范围](https://github.com/discourse/discourse/blob/6181d443c9532b9719a97b52d45d461d05fd52b2/plugins/discourse-rewind/app/services/discourse_rewind/action/base_report.rb) · [上游缓存实现](https://github.com/discourse/discourse/blob/6181d443c9532b9719a97b52d45d461d05fd52b2/plugins/discourse-rewind/app/services/discourse_rewind/fetch_reports.rb) · [Discourse 中文搜索分词源码](https://github.com/discourse/discourse/blob/6181d443c9532b9719a97b52d45d461d05fd52b2/lib/search.rb)

## 测试

在已安装插件的 Discourse 测试环境中运行。

```sh
LOAD_PLUGINS=1 bin/rspec plugins/discourse-rewind-chinese/spec \
  plugins/discourse-rewind/spec/actions/top_words_spec.rb \
  plugins/discourse-rewind/spec/services/fetch_reports_spec.rb
```

测试覆盖渲染后的 Markdown 清洗、真实结巴分词、混排关键词、停用词、单帖去重、帖子可见性、年度范围、开关和单用户缓存重算。开发环境可设置 `DISCOURSE_REWIND_USE_REAL_DATA=1` 并重启，使用真实发帖数据检查卡片。
