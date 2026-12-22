import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../state/app_scope.dart';
import '../../core/app_version.dart';
import '../../core/theme/apple_tokens.dart';
import '../../core/logging/app_log.dart';
import '../../core/net/proxy_runtime.dart';
import '../../core/platform/player_window.dart';
import '../../core/platform/window_service.dart';
import '../../core/utils/responsive.dart';
import '../../models/player_fit.dart';
import '../../models/site_config.dart';
import '../../models/source_health.dart';
import '../../models/user_data.dart';
import '../../models/windows_render.dart';
import '../../services/bundled_runtime.dart';
import '../../services/update/update_service.dart';
import '../../services/drive_login_service.dart';
import '../../services/file_dialog_service.dart';
import '../../services/fonts/hero_fonts.dart';
import '../../services/jvm/arm_bridge_runtime.dart';
import '../../services/kazumi/kazumi_rule.dart';
import '../../services/jvm/jvm_runtime.dart';
import '../../services/mpv_extension.dart';
import '../../services/py_runtime_service.dart';
import '../../state/app_state.dart';
import '../widgets/apple_widgets.dart';
import '../widgets/drive_cookie_dialog.dart';
import '../widgets/drive_web_login_dialog.dart';
import '../widgets/empty_state.dart';
import '../widgets/import_defaults_action.dart';
import '../widgets/import_sheet.dart';
import '../widgets/page_title_bar.dart';
import '../widgets/play_diagnosis_panel.dart';
import '../widgets/source_site_accordion.dart';
import '../widgets/uc_tv_login_dialog.dart';
import '../widgets/update_dialog.dart';
import 'downloads_page.dart';
import 'media_library_page.dart';
import 'settings/builtin_source_tiles.dart';
import 'settings/settings_artwork_dialog.dart';
import 'settings/settings_backup_dialogs.dart';
import 'settings/settings_boss_key_dialog.dart';
import 'settings/settings_danmaku_dialogs.dart';
import 'settings/settings_dav_dialogs.dart';
import 'settings/settings_dialog_common.dart';
import 'settings/settings_download_dialogs.dart';
import 'settings/settings_kazumi_dialog.dart';
import 'settings/settings_player_dialogs.dart';
import 'settings/settings_proxy_dialogs.dart';
import 'sync_page.dart';
import 'video_downloads_page.dart';

part 'settings/backup_section.dart';
part 'settings/common_tiles.dart';
part 'settings/font_packs_dialog.dart';
part 'settings/import_section.dart';
part 'settings/runtime_tiles.dart';
part 'settings/subscription_section.dart';
part 'settings/source_widgets.dart';
part 'settings/settings_page_sections.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => SettingsPageState();
}

class SettingsPageState extends State<SettingsPage> {
  final ScrollController _scroll = ScrollController();
  final GlobalKey<_SectionState> _playSectionKey = GlobalKey<_SectionState>();

  /// 当前父分类（分页）。原有分类都挂在下面四个父分类里。
  int _pageIndex = 0;

  static const int _contentPage = 0;
  static const int _playPage = 1;
  static const int _accountPage = 2;
  static const int _safetyPage = 3;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _selectPage(int index) {
    if (index == _pageIndex) return;
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() => _pageIndex = index);
  }

  Future<void> _exportSkipSegments(AppState app) async {
    final messenger = ScaffoldMessenger.of(context);
    final path = await FileDialogService.saveText(
      suggestedName: 'juju-skip-segments.json',
      text: app.skipSegmentsJson(),
    );
    messenger.showSnackBar(
      SnackBar(content: Text(path == null ? '已取消导出' : '已导出：$path')),
    );
  }

  Future<void> _importSkipSegments(AppState app) async {
    final messenger = ScaffoldMessenger.of(context);
    final path = await FileDialogService.pickFile(
      types: [FileDialogService.jsonType],
    );
    if (path == null) return;
    try {
      final text = await FileDialogService.readText(path);
      final count = await app.importSkipSegmentsJson(text);
      messenger.showSnackBar(SnackBar(content: Text('已导入 $count 条片头片尾记录')));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('导入失败：$e')));
    }
  }

  /// 网盘登录/凭据集中弹窗：设置页只保留入口，避免主页区块被 Cookie 配置挤满。
  Future<void> _openDriveAccounts(BuildContext context) async {
    final app = AppScope.of(context);
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        // 手机上缩小默认留白，给单行横排留出足够宽度，避免按钮被挤压。
        insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 24),
        contentPadding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
        title: const Text('网盘账户'),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: ListenableBuilder(
              listenable: app,
              builder: (ctx, _) => Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final provider in driveProviderNames.keys)
                    _DriveAccountRow(provider: provider, app: app),
                  const SizedBox(height: 6),
                  Text(
                    '凭据经本机系统加密后保存（Windows DPAPI），仅用于蜘蛛源取流；换机备份时请勿泄露。',
                    style: Theme.of(ctx).textTheme.labelSmall?.copyWith(
                      color: Theme.of(ctx).colorScheme.onSurface
                          .withValues(alpha: 0.72),
                      height: 1.5,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  /// WebDAV 服务器管理弹窗（同样从设置页独立出来）。
  Future<void> _openDavServers(BuildContext context) async {
    final app = AppScope.of(context);
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('WebDAV'),
        content: SizedBox(
          width: 560,
          child: SingleChildScrollView(
            child: ListenableBuilder(
              listenable: app,
              builder: (ctx, _) => DavServerList(app: app),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final theme = Theme.of(context);
    final isWindows =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
    final isAndroid =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    return LayoutBuilder(
      builder: (context, constraints) {
        final narrow = constraints.maxWidth < 760;
        // 平板：居中内容放宽（手机仍为 1000dp）。
        final tablet = Responsive.isTabletContext(context);
        return Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: Responsive.settingsMaxWidth(tablet: tablet),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                PageTitleBar(
                  title: '设置',
                  subtitle: Text(
                    '所有数据都只保存在这台设备上',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
                    ),
                  ),
                  padding: EdgeInsets.fromLTRB(
                    isAndroid ? 14 : (narrow ? 18 : 28),
                    8,
                    isAndroid ? 14 : (narrow ? 18 : 28),
                    0,
                  ),
                ),
                Expanded(
                  child: ListView(
                    controller: _scroll,
                    padding: EdgeInsets.fromLTRB(
                      isAndroid ? 14 : (narrow ? 18 : 28),
                      18,
                      isAndroid ? 14 : (narrow ? 18 : 28),
                      isAndroid ? 96 : 120,
                    ),
                    children: [
                      _SettingsPager(index: _pageIndex, onChanged: _selectPage),
                      const SizedBox(height: 16),
                      if (_pageIndex == _contentPage) ...[
                        // v3.0.1：导入入口提到最上面单独成组（唯一入口，仍在设置里）。
                        importTopSection(context, app),
                        // Fork：内置源（手动导入默认源、每 6 小时自动更新、发现新源）。
                        _Section(
                          title: '内置源',
                          collapsible: true,
                          initiallyExpanded: false,
                          summary: const Text('每 6 小时自动更新；可发现新源'),
                          child: BuiltinSourceTiles(app: app),
                        ),
                        subscriptionSection(context, app),
                        const SizedBox(height: 16),
                        _KazumiRulesSection(app: app),
                      ],
                      if (_pageIndex == _accountPage && !kIsWeb) ...[
                        _AccountCardSection(
                          app: app,
                          onOpenDriveAccounts: _openDriveAccounts,
                          onOpenDavServers: _openDavServers,
                        ),
                      ],
                      if (_pageIndex == _playPage) ...[
                        _AppearanceSection(app: app),
                        const SizedBox(height: 16),
                        _InterfaceHomeSection(app: app),
                        const SizedBox(height: 16),
                        _PlaybackBehaviorSection(
                          app: app,
                          playSectionKey: _playSectionKey,
                        ),
                        const SizedBox(height: 16),
                        // 解码内核只在 Android 有实际作用：桌面端固定走 FFmpeg/libmdk，
                        // 没有 ExoPlayer 可回落，player_page._ensureFvp() 在非 Android
                        // 直接 return，这个开关点了也不生效。
                        if (!kIsWeb &&
                            defaultTargetPlatform ==
                                TargetPlatform.android) ...[
                          _DecoderSection(app: app),
                          const SizedBox(height: 16),
                        ],
                        // Windows MDK 渲染偏好（上游 94b532f）：仅 Windows
                        // 内置播放器有实际作用，其他平台不显示死开关。
                        if (!kIsWeb &&
                            defaultTargetPlatform ==
                                TargetPlatform.windows) ...[
                          _WindowsRenderSection(app: app),
                          const SizedBox(height: 16),
                        ],
                        _BufferCacheSection(app: app),
                        const SizedBox(height: 16),
                        _PicturePlayerSection(app: app),
                        const SizedBox(height: 16),
                        _DownloadDriveSection(app: app),
                        const SizedBox(height: 16),
                        _SyncMediaSection(app: app),
                        const SizedBox(height: 16),
                        _NetworkSection(app: app),

                        const SizedBox(height: 16),
                        _SubtitleDanmakuSection(app: app),
                        if (isWindows || isAndroid) ...[
                          const SizedBox(height: 16),
                          _RuntimeSection(isWindows: isWindows),
                        ],
                        if (!kIsWeb) ...[
                          const SizedBox(height: 16),
                          _PerformanceSection(app: app),
                        ],
                      ],
                      if (_pageIndex == _safetyPage) ...[
                        _PrivacySection(app: app),
                      ],
                      if (_pageIndex == _accountPage) ...[
                        if (!kIsWeb) const SizedBox(height: 16),
                        dataBackupSection(context, app, this),
                      ],
                      if (_pageIndex == _safetyPage) ...[
                        const SizedBox(height: 16),
                        _AboutSection(app: app, onCheckUpdates: _checkUpdates),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// 手动检查更新：没有新版本就给一条提示，有就直接弹更新框。
  Future<void> _checkUpdates(BuildContext context) async {
    settingsSnack(context, '正在检查更新…');
    final release = await UpdateService().check();
    if (!context.mounted) return;
    if (release == null) {
      settingsSnack(context, '已经是最新版本（v$kAppVersion）');
      return;
    }
    await showUpdateDialog(context, release);
  }

  Future<bool?> _confirm(BuildContext context, String title, String message) {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('确认'),
          ),
        ],
      ),
    );
  }
}

/// 设置页的父分类（分页）。原有的可折叠分类分别挂在这四页下面。
const _allSettingsPages = <(IconData, String)>[
  (Icons.video_library_outlined, '内容与订阅'),
  (Icons.play_circle_outline_rounded, '播放与外观'),
  (Icons.cloud_outlined, '网盘与数据'),
  (Icons.shield_outlined, '安全与关于'),
];

/// 分页条要显示的 (真实下标, 图标, 标题)。
///
/// 砍掉的两页在电视上没有意义：
///   · 「安全与关于」= 老板键 —— TV 没人用老板键；
///   · 「播放与外观」= 主题色 / 字号 / 快捷键 / 性能调参 —— 遥控器上很难操作，
///     而且 TV 的外观基本是固定的深色大屏。
///
/// 当前构建下分页条要显示的 (真实下标, 图标, 标题)。
List<(int, IconData, String)> get _visibleSettingsPages => [
  for (final i in List<int>.generate(_allSettingsPages.length, (x) => x))
    (i, _allSettingsPages[i].$1, _allSettingsPages[i].$2),
];

/// 设置页卡片容器：Apple 分组卡片（14 圆角），全平台同一套样式。
class _SettingsCard extends StatelessWidget {
  const _SettingsCard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    return Container(
      decoration: BoxDecoration(
        color: AppleTokens.card(brightness),
        borderRadius: BorderRadius.circular(AppleTokens.radiusGroup),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
        // B1 smoke 暴露：卡片 DecoratedBox 直接包 ListTile 会触发
        // framework 断言且水波纹被底色盖住；透明 Material 让
        // ListTile 在卡片内自绘背景/水波，视觉底色不变。
        child: Material(type: MaterialType.transparency, child: child),
      ),
    );
  }
}

class _SettingsPager extends StatelessWidget {
  const _SettingsPager({required this.index, required this.onChanged});

  final int index;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final brightness = theme.brightness;
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: AppleTokens.searchField(brightness),
        borderRadius: BorderRadius.circular(AppleTokens.radiusSegmented),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final page in _visibleSettingsPages)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 1),
                child: InkWell(
                  onTap: () => onChanged(page.$1),
                  borderRadius: BorderRadius.circular(
                    AppleTokens.radiusSegmentedSelected,
                  ),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: index == page.$1
                          ? AppleTokens.card(brightness)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(
                        AppleTokens.radiusSegmentedSelected,
                      ),
                      boxShadow: index == page.$1
                          ? [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.15),
                                blurRadius: 4,
                                offset: const Offset(0, 1),
                              ),
                            ]
                          : null,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          page.$2,
                          size: 16,
                          color: index == page.$1
                              ? theme.colorScheme.onSurface
                              : AppleTokens.secondaryText(brightness),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          page.$3,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: index == page.$1
                                ? theme.colorScheme.onSurface
                                : AppleTokens.secondaryText(brightness),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Section extends StatefulWidget {
  const _Section({
    super.key,
    required this.title,
    required this.child,
    this.trailing,
    this.collapsible = true,
    this.initiallyExpanded = false,
    this.summary,
  });

  final String title;
  final Widget child;
  final Widget? trailing;

  /// 设置页的每个父分类都必须可折叠（默认收起），点标题栏切换。
  final bool collapsible;
  final bool initiallyExpanded;

  /// 折叠时替代内容显示的一行摘要。
  final Widget? summary;

  @override
  State<_Section> createState() => _SectionState();
}

class _SectionState extends State<_Section> {
  late bool _expanded = widget.initiallyExpanded;

  /// 供设置页跳转展开使用（折叠态下的 child 不在树里）。
  void expand() {
    if (!widget.collapsible || _expanded) return;
    setState(() => _expanded = true);
  }

  @override
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final brightness = theme.brightness;
    final showBody = !widget.collapsible || _expanded;
    // Apple 分组标题：13pt 半粗体说明灰，标题在卡片外面；折叠箭头留在同一行。
    final header = InkWell(
      onTap: widget.collapsible
          ? () => setState(() => _expanded = !_expanded)
          : null,
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(2, 0, 2, 8),
        child: Row(
          children: [
            Expanded(
              child: Text(
                widget.title,
                style: TextStyle(
                  fontSize: AppleTokens.footnoteSize,
                  fontWeight: FontWeight.w600,
                  color: AppleTokens.caption(brightness),
                  letterSpacing: 0.4,
                ),
              ),
            ),
            ?widget.trailing,
            if (widget.collapsible) ...[
              const SizedBox(width: 4),
              AnimatedRotation(
                turns: _expanded ? 0.5 : 0,
                duration: const Duration(milliseconds: 150),
                child: Icon(
                  Icons.expand_more_rounded,
                  size: 20,
                  color: AppleTokens.secondaryText(brightness),
                ),
              ),
            ],
          ],
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          if (showBody || widget.summary != null)
            Container(
              decoration: BoxDecoration(
                color: AppleTokens.card(brightness),
                borderRadius: BorderRadius.circular(AppleTokens.radiusGroup),
              ),
              clipBehavior: Clip.antiAlias,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 6,
                ),
                // 同 _SettingsCard：透明 Material 隔开卡片底色与内部
                // ListTile，避免 framework 断言且水波纹被底色盖住。
                child: Material(
                  type: MaterialType.transparency,
                  child: showBody ? widget.child : widget.summary!,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
