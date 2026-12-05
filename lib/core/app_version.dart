/// 应用版本号：与 `pubspec.yaml` 的 `version:` 保持一致（有测试守护）。
/// Fork：跟随本仓库的 tag（v0.1.2），不再用上游的 1.5.1，否则应用内
/// 检查更新拿远端 0.1.x 跟本地 1.5.1 比，永远判“已是最新”。
const String kAppVersion = '0.1.2';

/// 检查更新走的仓库。
/// Fork：指到本仓库，不再指向上游，否则应用内更新会提示装回上游版，
/// 丢掉内置源等 fork 改动；安卓端也可能因此下到错平台的包（上游 #54）。
const String kGithubRepo = 'Sunnnnnnnnnnnny/video-app-misatv';

/// 更新弹窗里的「网盘下载」地址。
const String kUpdateNetdiskUrl =
    'https://1824896562.share.123pan.cn/123pan/syh2jv-wt26h?pwd=Misa#';

/// release 页面（下载不到资产时的兜底）。
const String kReleasesUrl = 'https://github.com/$kGithubRepo/releases/latest';
