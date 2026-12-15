# 聚剧 v3.0.9 开发日志与问题处理留痕

> 版本：3.0.9+29 · 分支 `main`（与 `selective/upstream-features` 同步）· 2026-12-15
> 事实来源：用户 2026-12-15「那你看看有没有好用的源」；同日「能直接全部同意吗」
> （blanket 批准源的增删换与发版，不再逐项确认）

## 1. 总览

v3.0.8 发版次日，用户问 GitHub 上有没有好用的源。调研头部接口仓库五个
（qist / 2hacc / scovis / noimank / 一木，原始数据在
`~/workspace/goals/misatv-fork/hidden_files/source-research-2026-12-15/`），
结论是只加一个：**qist 的 jsm 合集**。内置源 13 条变 14 条，其余源全部不动。
本版没有功能代码改动，只有内置源清单、版本号与记录。

## 2. 源调研结论摘要

- **加：qist jsm**（`qist/tvbox`，配置
  `https://raw.githubusercontent.com/qist/tvbox/master/jsm.json`）。
  152 站（JAR 110 / CMS 17 / JS 15 / PY 10）；仓库由
  github-actions[bot] 每日自动更新源与 `jar/spider.jar`（调研当天
  2026-12-15 05:31 UTC 就有 bot 提交），维护新鲜度是候选里最好的。
  配置含 5 组 lives（live / ipv6 / zbds / cntv / 中文），靠现有过滤处理：
  lives 不导入、站点里也没有直播站混入（实抓核对过）。spider 与
  js/py 站点用相对路径（`./jar/spider.jar;md5;…`、`./js/豆瓣.js` 等），
  导入器 `ConfigParser.fixContentPath` 会按配置 URL 解析，已核实。
- **备选未加：香雅情、无名**。源本身不差，但简洁优先、源不在多，
  这次不加；以后现有源大面积失效时再启用。
- **不加：停更/无主配置的仓库**。2hacc/TVBox 整一年未更新
  （最后提交 2024-12-15）；一木（xianyuyimu/TVBOX-）已声明停更、
  配置停在 2024-09、多线路抽样全抓取失败；scovis/TVBox 只是 README
  汇总清单加 R18 单仓，没有可直接导入的主配置；noimank 是 15 仓多仓，
  与现有小盒子/拾光/挺好三个多仓重叠面大，不再叠。
- **不动的现有源**：0827 / 小马 / 老刘备不删（蜘蛛站仍待用户真机验，
  本机只能查 CMS 死活，证据不够不删）；王二小地址不换（旧址还活）。

## 3. 改动清单

- `assets/builtin-sources.json`：新增 qist 条目（id `qist-jsm`，priority 1，
  附 repo 地址与说明）；清单 version 3.0.1 → 3.0.9，updated_at 2026-12-15。
- `lib/services/builtin_sources.dart`：`kBuiltinSourcesVersion` 同步 3.0.9，
  注释补 v3.0.9 变更说明。
- `test/builtin_sources_test.dart`：数量断言 13 → 14（清单长度、导入总数、
  进度文案 `1/14:…` / `14/14:qist`、第二遍跳过数 12 → 13），
  并加一条 qist 在清单内的断言。假 HTTP 响应按清单文件动态生成，
  新源自动有响应，不用改假数据。
- 版本号：`pubspec.yaml` 3.0.9+29，`lib/core/app_version.dart`
  的 `kAppVersion` 同步升 3.0.9（v3.0.8 教训：漏升会导致设置页显示错
  版本、更新检查循环提示）。
- `CHANGELOG.md` 补 3.0.9 条目；本文件。

## 4. 验证状态（如实）

- jsm.json 实抓核对（2026-12-15）：152 站，构成 JAR 110 / CMS 17 /
  JS 15 / PY 10 与调研一致；lives 5 组；站点里无直播站；相对路径
  spider/js/py/ext 均在，导入器可解析。
- CMS 站抽样能播率**无法确认**：本机网络出口连国内采集站媒体 CDN
  大面积 SSL 握手超时/断连，0 确认能播不等于源不能播（与 2026-12-06
  深查 5/25 的结论一致，是网络问题不是源的问题）。
- JAR 站播放待真机验（本机验不了）。用户装新版后需删旧订阅、重新
  导入默认源才能看到 qist（内置源不自动导入）。
- flutter analyze 干净；本地单测 builtin_sources（8 个）与
  app_version/update_service（24 个）全过。
- 发版补记（2026-12-15）：推送走 REST API 复制提交，2 个提交
  （`9374822` 新增 qist、`2d39a98` 版本与记录）SHA 与本地一致，
  main 与 `selective/upstream-features` 同步到 `2d39a98`，tag v3.0.9
  指向 `2d39a98`。push CI run 49483376547 全绿（analyze+test +
  Windows）。release-tag.yml 如预期失败（RELEASE_PAT 失效），
  Release 改用 API 创建，release 事件触发双构建：安卓 run 49484984129、
  Windows run 49484984060 均 success。双包已挂 Release 并验直链
  HTTP 200：`JuJu-android-v3.0.9-arm64.apk` 85,173,515 字节，
  `JuJu-windows-v3.0.9-x64.zip` 212,472,849 字节。
  Release：https://github.com/Sunnnnnnnnnnnny/video-app-misatv/releases/tag/v3.0.9

## 5. 发版方式

仓库 secret `RELEASE_PAT` 已失效（v3.0.8 时确认），release-tag.yml
自动发版会失败；与 v3.0.8 相同，推送走 GitHub REST API 复制提交，
CI 打安卓 + Windows 双包，Release 用 API 直接建并挂包。不动任何 secret，
等用户有空在仓库 Settings 里刷新 RELEASE_PAT。
