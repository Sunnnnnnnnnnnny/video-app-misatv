part of '../settings_page.dart';

// B4 build 瘦身（v3.4.4）：settings_page build 内各分页分组 widget 外提到
// 本文件（本地独有 part），原文件只留分页接线。纯搬运：布局参数/样式/
// 文案/交互与外提前逐行一致，状态经 AppState 参数、回调经构造参数传递；
// 同库 part 使 _Section/_ActionRow 等私有符号无需公开化。

/// B4 外提：设置「内容」页 Kazumi 规则分组（原 settings_page build 内）。
class _KazumiRulesSection extends StatelessWidget {
  const _KazumiRulesSection({required this.app});

  final AppState app;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return _Section(
      title: 'Kazumi 规则',
      collapsible: true,
      initiallyExpanded: false,
      trailing: Text(
        '${app.kazumiRules.length} 条',
        style: theme.textTheme.labelSmall,
      ),
      child: app.kazumiRules.isEmpty
          ? EmptyState(
              icon: Icons.auto_awesome_outlined,
              title: '还没有 Kazumi 规则',
              message: '从官方仓库导入动漫源规则；首页显示每日新番，点开可按片名搜索',
              compact: true,
              action: FilledButton.tonalIcon(
                onPressed: () => _importKazumiFromRepo(context, app),
                icon: const Icon(Icons.cloud_download_outlined),
                label: const Text('导入官方规则'),
              ),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  children: [
                    TextButton.icon(
                      onPressed: () => _importKazumiFromRepo(context, app),
                      icon: const Icon(Icons.cloud_download_outlined, size: 17),
                      label: const Text('导入官方规则'),
                    ),
                    if (!kIsWeb)
                      TextButton.icon(
                        onPressed: () => _importKazumiFile(context, app),
                        icon: const Icon(Icons.file_open_outlined, size: 17),
                        label: const Text('本地 JSON'),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                for (final rule in app.kazumiRules)
                  KazumiRuleRow(
                    rule: rule,
                    onDelete: () => _deleteKazumiRule(context, app, rule),
                  ),
              ],
            ),
    );
  }
}

/// B4 外提：设置「账户」页网盘账户/WebDAV/免登录直链卡片。
class _AccountCardSection extends StatelessWidget {
  const _AccountCardSection({
    required this.app,
    required this.onOpenDriveAccounts,
    required this.onOpenDavServers,
  });

  final AppState app;
  final Future<void> Function(BuildContext) onOpenDriveAccounts;
  final Future<void> Function(BuildContext) onOpenDavServers;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // 这两项只弹窗、没有可展开的子内容，但也必须像其他设置分类
    // 一样落在卡片里；直接放 ListTile 会变成一条裸露在页面
    // 背景上的深色长条，和上下卡片之间像被切开。
    return _SettingsCard(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _ActionRow(
            icon: Icons.cloud_outlined,
            title: '网盘账户',
            subtitle: driveAccountsSubtitle(app),
            onTap: () => onOpenDriveAccounts(context),
          ),
          Divider(
            height: 1,
            thickness: 1,
            color: theme.colorScheme.outlineVariant.withValues(alpha: 0.35),
          ),
          _ActionRow(
            icon: Icons.folder_shared_outlined,
            title: 'WebDAV',
            subtitle: '${app.davService.servers.length} 个服务器',
            onTap: () => onOpenDavServers(context),
          ),
          Divider(
            height: 1,
            thickness: 1,
            color: theme.colorScheme.outlineVariant.withValues(alpha: 0.35),
          ),
          // fork 适配：上游的开关在功能页（fork 已删），改放这里，
          // 否则 driveGuestLinks 默认关且无处开启，整条游客取链
          // 就是死代码。
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            title: const Text('网盘免登录直链'),
            subtitle: const Text(
              '没绑定夸克 / UC 账号时，用游客身份直接解析分享并播放；'
              '只读分享，不转存、不写入网盘。游客直链限速更狠，'
              '大文件容易缓冲；已绑定账号时仍优先走账号链路',
            ),
            value: app.playerSettings.driveGuestLinks,
            onChanged: (value) => app.setPlayerSettings(
              app.playerSettings.copyWith(driveGuestLinks: value),
            ),
          ),
        ],
      ),
    );
  }
}

/// B4 外提：设置「播放」页外观分组。
class _AppearanceSection extends StatelessWidget {
  const _AppearanceSection({required this.app});

  final AppState app;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return _Section(
      title: '外观',
      collapsible: true,
      initiallyExpanded: false,
      trailing: Text(
        _themeModeLabel(app.themeMode),
        style: theme.textTheme.labelSmall,
      ),
      summary: _AppearanceSummary(app: app),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _ThemeModeTabs(
            value: app.themeMode,
            onChanged: (mode) => app.setThemeMode(mode),
          ),
          const SizedBox(height: 18),
          Text('主题色', style: theme.textTheme.labelMedium),
          const SizedBox(height: 10),
          Wrap(
            spacing: 12,
            children: [
              for (var i = 0; i < AppState.accentPalette.length; i++)
                _AccentDot(
                  color: AppState.accentPalette[i],
                  selected: app.accentIndex == i,
                  onTap: () => app.setAccentIndex(i),
                ),
            ],
          ),
          const SizedBox(height: 18),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('首页台词轮换'),
            subtitle: const Text(
              '首页顶部每 30 秒轮换一句影视台词，点击可按片名搜索；关闭后连 LOGO 与档案名一起收起，导入按钮下移到「N 个可用站点」那一行',
            ),
            value: app.showMovieQuotes,
            onChanged: (value) => app.setShowMovieQuotes(value),
          ),
          // 只有 Windows 能另开窗口；其余平台不给一个按了没反应的开关。
          if (supportsStandalonePlayerWindow)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('内置播放器独立窗口'),
              subtitle: const Text(
                '在软件主界面之外打开独立播放器窗口，主界面保持可见；'
                '关闭则像现在一样在软件主界面内播放',
              ),
              value: app.playerSettings.popOutPlayer,
              onChanged: (value) async {
                await app.setPlayerSettings(
                  app.playerSettings.copyWith(popOutPlayer: value),
                );
                if (!context.mounted) return;
                settingsSnack(
                  context,
                  !value ? '内置播放器已改为嵌入主界面' : '内置播放器将以独立窗口打开',
                );
              },
            ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('允许拖动小窗'),
            subtitle: const Text('小窗模式下按住画面即可拖动窗口；关闭时只有顶栏能拖'),
            value: app.playerSettings.miniWindowDragAnywhere,
            onChanged: (value) => app.setPlayerSettings(
              app.playerSettings.copyWith(miniWindowDragAnywhere: value),
            ),
          ),
          _ActionRow(
            icon: Icons.image_outlined,
            title: 'TMDB 封面',
            subtitle: tmdbCredentialLabel(
              app.playerSettings.tmdbApiKey,
              app.playerSettings.tmdbReadToken,
            ),
            onTap: () => openArtworkSettings(context, app),
          ),
        ],
      ),
    );
  }
}

/// B4 外提：设置「播放」页界面与首页分组。
class _InterfaceHomeSection extends StatelessWidget {
  const _InterfaceHomeSection({required this.app});

  final AppState app;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return _Section(
      title: '界面与首页',
      collapsible: true,
      initiallyExpanded: false,
      trailing: Text('标准布局', style: theme.textTheme.labelSmall),
      summary: Text(
        '台词轮换：${app.showMovieQuotes ? '开' : '关'}'
        ' · 每行 ${app.homeColumns == 0 ? '自动' : '${app.homeColumns} 个'}',
        style: theme.textTheme.labelSmall?.copyWith(
          color: theme.colorScheme.onSurface.withValues(alpha: 0.45),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 4),
          Text('分类浏览方式', style: theme.textTheme.labelMedium),
          const SizedBox(height: 4),
          Text(
            '换页：底部上一页 / 下一页；瀑布：滑到底自动加载下一页',
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final item in const [(0, '换页'), (1, '瀑布')])
                ChoiceChip(
                  label: Text(item.$2),
                  selected: app.homeBrowseMode == item.$1,
                  onSelected: (_) => app.setHomeBrowseMode(item.$1),
                ),
            ],
          ),
          const SizedBox(height: 18),
          Text('首页每行封面', style: theme.textTheme.labelMedium),
          const SizedBox(height: 4),
          Text(
            '默认窗口大小下一行显示几个封面；自动 = 随窗口宽度排列',
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final item in const [
                (0, '自动'),
                (4, '4 个'),
                (5, '5 个'),
                (6, '6 个'),
                (7, '7 个'),
                (8, '8 个'),
              ])
                ChoiceChip(
                  label: Text(item.$2),
                  selected: app.homeColumns == item.$1,
                  onSelected: (_) => app.setHomeColumns(item.$1),
                ),
            ],
          ),
          if (supportsAppWindowSize) ...[
            const SizedBox(height: 18),
            Text('窗口尺寸', style: theme.textTheme.labelMedium),
            const SizedBox(height: 4),
            Text(
              app.rememberedWindowSize == null
                  ? '未记忆：启动时按显示器比例自动计算'
                  : '已记忆 ${app.rememberedWindowSize!.width.round()} × '
                        '${app.rememberedWindowSize!.height.round()}，'
                        '下次启动使用',
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                FilledButton.tonalIcon(
                  onPressed: () async {
                    final size = await currentAppWindowSize();
                    if (size == null) return;
                    await app.setRememberedWindowSize(size);
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          '已记住窗口尺寸 '
                          '${size.width.round()} × '
                          '${size.height.round()}',
                        ),
                      ),
                    );
                  },
                  icon: const Icon(Icons.aspect_ratio_rounded),
                  label: const Text('记住当前窗口尺寸'),
                ),
                if (app.rememberedWindowSize != null)
                  TextButton(
                    onPressed: () => app.setRememberedWindowSize(null),
                    child: const Text('恢复默认'),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// B4 外提：设置「播放」页播放行为分组。
class _PlaybackBehaviorSection extends StatelessWidget {
  const _PlaybackBehaviorSection({
    required this.app,
    required this.playSectionKey,
  });

  final AppState app;
  final GlobalKey<_SectionState> playSectionKey;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return _Section(
      key: playSectionKey,
      title: '播放行为',
      collapsible: true,
      initiallyExpanded: false,
      trailing: Text(
        '连播 ${app.playerSettings.autoPlayNext ? '开' : '关'}'
        ' · 换线 ${app.playerSettings.autoSwitchLine ? '开' : '关'}',
        style: theme.textTheme.labelSmall,
      ),
      summary: _PlaySummary(app: app),
      child: Column(
        children: [
          SwitchListTile.adaptive(
            value: app.playerSettings.autoPlayNext,
            onChanged: (v) => app.setPlayerSettings(
              app.playerSettings.copyWith(autoPlayNext: v),
            ),
            title: const Text('自动连播下一集'),
            subtitle: const Text('当前集播放结束后自动切换'),
            contentPadding: EdgeInsets.zero,
          ),
          SwitchListTile.adaptive(
            value: app.playerSettings.autoSwitchLine,
            onChanged: (v) => app.setPlayerSettings(
              app.playerSettings.copyWith(autoSwitchLine: v),
            ),
            title: const Text('自动换线路'),
            subtitle: const Text(
              '当前线路播放失败时自动尝试下一条线路；'
              '本源线路都失败后再搜索其他源的相同片名',
            ),
            contentPadding: EdgeInsets.zero,
          ),
          SwitchListTile.adaptive(
            value: app.playerSettings.rememberProgress,
            onChanged: (v) => app.setPlayerSettings(
              app.playerSettings.copyWith(rememberProgress: v),
            ),
            title: const Text('记住播放进度'),
            subtitle: const Text('退出播放器时保存进度，下次继续'),
            contentPadding: EdgeInsets.zero,
          ),
          SwitchListTile.adaptive(
            value: app.playerSettings.incognito,
            onChanged: (v) => app.setPlayerSettings(
              app.playerSettings.copyWith(incognito: v),
            ),
            title: const Text('无痕模式'),
            subtitle: const Text(
              '所有播放都不写入观看历史、不保存断点进度；'
              '播放器内仍可对单次播放临时关闭',
            ),
            contentPadding: EdgeInsets.zero,
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('历史保留条数'),
            subtitle: const Text('超出后按更新时间淘汰最旧记录（30–500）'),
            trailing: DropdownButton<int>(
              value: app.playerSettings.historyLimit,
              underline: const SizedBox.shrink(),
              items: [
                for (final value in ({
                  30,
                  50,
                  100,
                  200,
                  300,
                  500,
                  app.playerSettings.historyLimit,
                }.toList()..sort()))
                  DropdownMenuItem(value: value, child: Text('$value 条')),
              ],
              onChanged: (value) {
                if (value == null) return;
                app.setPlayerSettings(
                  app.playerSettings.copyWith(historyLimit: value),
                );
              },
            ),
          ),
          SwitchListTile.adaptive(
            value: app.playerSettings.doubleTapPlayback,
            onChanged: (v) => app.setPlayerSettings(
              app.playerSettings.copyWith(doubleTapPlayback: v),
            ),
            title: const Text('双击画面暂停或继续'),
            subtitle: const Text('适用于内置点播播放器，关闭时双击切换全屏'),
            contentPadding: EdgeInsets.zero,
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('默认播放速度'),
            subtitle: const Text(
              '没记住倍速的剧按这个速度起播；播放器里选档只改本次，'
              '「记住本剧」才按剧保存',
            ),
            trailing: DropdownButton<double>(
              value: app.playerSettings.speed,
              underline: const SizedBox.shrink(),
              items: [
                for (final rate in (<double>{
                  0.5,
                  0.75,
                  1.0,
                  1.25,
                  1.5,
                  2.0,
                  app.playerSettings.speed,
                }.toList()..sort()))
                  DropdownMenuItem(
                    value: rate,
                    child: Text(
                      '${rate.toStringAsFixed(rate % 1 == 0 ? 0 : 2)}x',
                    ),
                  ),
              ],
              onChanged: (value) {
                if (value == null) return;
                app.setPlayerSettings(
                  app.playerSettings.copyWith(speed: value),
                );
              },
            ),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('长按快进倍率'),
            subtitle: const Text('按住画面临时加速，松开恢复原倍速；关闭后长按不变速'),
            trailing: DropdownButton<double>(
              value: app.playerSettings.holdToSpeedRate,
              underline: const SizedBox.shrink(),
              items: [
                for (final rate in kHoldToSpeedRateChoices)
                  DropdownMenuItem(
                    value: rate,
                    child: Text(holdToSpeedRateLabel(rate)),
                  ),
              ],
              onChanged: (value) {
                if (value == null) return;
                app.setPlayerSettings(
                  app.playerSettings.copyWith(holdToSpeedRate: value),
                );
              },
            ),
          ),
          SwitchListTile.adaptive(
            value: app.playerSettings.chromeOnMouseMove,
            onChanged: (v) => app.setPlayerSettings(
              app.playerSettings.copyWith(chromeOnMouseMove: v),
            ),
            title: const Text('鼠标移动唤出控制栏'),
            subtitle: const Text(
              '移动鼠标就显示顶栏 / 底栏，静止几秒后自动收起；'
              '关闭后需要单击画面才唤出',
            ),
            contentPadding: EdgeInsets.zero,
          ),
          SwitchListTile.adaptive(
            value: app.playerSettings.m3u8Purify,
            onChanged: (v) => app.setPlayerSettings(
              app.playerSettings.copyWith(m3u8Purify: v),
            ),
            title: const Text('m3u8 去广告'),
            subtitle: const Text('点播清单播放前清洗广告分段（启发式，默认关）'),
            contentPadding: EdgeInsets.zero,
          ),
        ],
      ),
    );
  }
}

/// B4 外提：设置「播放」页解码内核分组（仅 Android 显示，条件留在 build）。
class _DecoderSection extends StatelessWidget {
  const _DecoderSection({required this.app});

  final AppState app;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return _Section(
      title: '解码内核',
      collapsible: true,
      initiallyExpanded: false,
      trailing: Text(
        app.playerSettings.useFfmpeg ? 'FFmpeg/libmdk' : '系统 ExoPlayer',
        style: theme.textTheme.labelSmall,
      ),
      summary: Text(
        app.playerSettings.useFfmpeg
            ? '已启用 FFmpeg/libmdk 解码，兼容更多编码'
            : '使用系统 ExoPlayer；如部分源放不动可开启',
        style: theme.textTheme.labelSmall?.copyWith(
          color: theme.colorScheme.onSurface.withValues(alpha: 0.45),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SwitchListTile.adaptive(
            value: app.playerSettings.useFfmpeg,
            onChanged: (v) => app.setPlayerSettings(
              app.playerSettings.copyWith(useFfmpeg: v),
            ),
            title: const Text('FFmpeg 解码内核'),
            subtitle: const Text(
              '安卓端用 FFmpeg/libmdk 解码，兼容更多编码与封装；'
              '关闭回落系统 ExoPlayer。开启后重开播放器即生效，'
              '彻底关闭建议重启 App',
            ),
            secondary: const SizedBox(width: 20),
            contentPadding: EdgeInsets.zero,
          ),
          const SizedBox(height: 10),
          Text(
            '提示：若某源用系统播放器放不动，可开启本项；'
            '若开启后画面异常或闪退，关掉即回落系统播放器。',
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
            ),
          ),
        ],
      ),
    );
  }
}

/// B4 外提：设置「播放」页缓冲与缓存分组。
class _BufferCacheSection extends StatelessWidget {
  const _BufferCacheSection({required this.app});

  final AppState app;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return _Section(
      title: '缓冲与缓存',
      collapsible: true,
      initiallyExpanded: false,
      trailing: Text(
        app.playerSettings.streamCache ? '边播边缓存' : '不缓存',
        style: theme.textTheme.labelSmall,
      ),
      summary: Text(
        '预缓冲 ${app.playerSettings.bufferMinSec.toStringAsFixed(1)}s'
        ' · 最大 ${app.playerSettings.bufferMaxSec.toStringAsFixed(0)}s'
        ' · 缓存 ${app.playerSettings.streamCache ? '${app.playerSettings.streamCacheMb}MB' : '关'}',
        style: theme.textTheme.labelSmall?.copyWith(
          color: theme.colorScheme.onSurface.withValues(alpha: 0.45),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _ActionRow(
            icon: Icons.memory_rounded,
            title: '播放缓冲',
            subtitle:
                '起播预缓冲 '
                '${app.playerSettings.bufferMinSec.toStringAsFixed(1)}s · '
                '最大缓冲 '
                '${app.playerSettings.bufferMaxSec.toStringAsFixed(0)}s',
            onTap: () => editBufferSettings(context, app),
          ),
          SwitchListTile.adaptive(
            value: app.playerSettings.streamCache,
            onChanged: (v) => app.setPlayerSettings(
              app.playerSettings.copyWith(streamCache: v),
            ),
            title: const Text('边播边缓存'),
            subtitle: const Text('把已下行的分片存到本地：重看、拖回看过的位置直接读盘，不再回源'),
            contentPadding: EdgeInsets.zero,
          ),
          _ActionRow(
            icon: Icons.sd_storage_outlined,
            title: '缓存容量上限',
            subtitle:
                '${app.playerSettings.streamCacheMb} MB'
                '（超出后按最久未使用淘汰）',
            onTap: () => pickStreamCacheSize(context, app),
          ),
          _ActionRow(
            icon: Icons.cleaning_services_outlined,
            title: '清空播放缓存',
            subtitle: '只清理边播缓存目录，不影响收藏 / 历史 / 订阅',
            onTap: () => clearStreamCache(context),
          ),
        ],
      ),
    );
  }
}

/// B4 外提：设置「播放」页画面与播放器分组。
class _PicturePlayerSection extends StatelessWidget {
  const _PicturePlayerSection({required this.app});

  final AppState app;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return _Section(
      title: '画面与播放器',
      collapsible: true,
      initiallyExpanded: false,
      trailing: Text(
        playerFitLabel(app.playerSettings.fit),
        style: theme.textTheme.labelSmall,
      ),
      summary: Text(
        '${playerFitLabel(app.playerSettings.fit)}'
        ' · ${defaultPlayerLabel(app)}',
        style: theme.textTheme.labelSmall?.copyWith(
          color: theme.colorScheme.onSurface.withValues(alpha: 0.45),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _ActionRow(
            icon: Icons.aspect_ratio_rounded,
            title: '画面比例',
            subtitle: playerFitLabel(app.playerSettings.fit),
            onTap: () => pickPlayerFit(context, app),
          ),
          if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows) ...[
            _ActionRow(
              icon: Icons.play_circle_outline_rounded,
              title: '默认播放器',
              subtitle: defaultPlayerLabel(app),
              onTap: () => pickDefaultPlayer(context, app),
            ),
            _ActionRow(
              icon: Icons.open_in_new_rounded,
              title: '自定义第三方播放器',
              subtitle: app.playerSettings.externalPlayers.isEmpty
                  ? '未添加；可直接选择播放器 exe，无需安装识别'
                  : '已添加 ${app.playerSettings.externalPlayers.length} 个播放器',
              onTap: () => editExternalPlayers(context),
            ),
          ],
        ],
      ),
    );
  }
}

/// B4 外提：设置「播放」页下载与网盘分组。
class _DownloadDriveSection extends StatelessWidget {
  const _DownloadDriveSection({required this.app});

  final AppState app;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return _Section(
      title: '下载与网盘',
      collapsible: true,
      initiallyExpanded: false,
      trailing: Text(
        app.xunleiAccount.loggedIn ? '迅雷已登录' : '只用 aria2',
        style: theme.textTheme.labelSmall,
      ),
      summary: Text(
        '迅雷云盘：${app.xunleiAccount.loggedIn ? app.xunleiAccount.displayName : '未登录'}'
        ' · 下载 ${app.videoDownloads.records.length} 个'
        ' · 磁力目录：${app.playerSettings.magnetDownloadDir.isEmpty ? '默认' : '自定义'}',
        style: theme.textTheme.labelSmall?.copyWith(
          color: theme.colorScheme.onSurface.withValues(alpha: 0.45),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _ActionRow(
            icon: Icons.download_done_rounded,
            title: '下载管理',
            subtitle:
                '播放器下载的视频与边播缓存；'
                '支持暂停 / 继续 / 删除，也可只清记录、保留文件',
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const VideoDownloadsPage(),
              ),
            ),
          ),
          _ActionRow(
            icon: Icons.cloud_download_outlined,
            title: '迅雷云盘',
            subtitle: app.xunleiAccount.loggedIn
                ? '${app.xunleiAccount.displayName} · '
                      '磁力优先走云端离线下载'
                : '未登录；支持账号密码（含短信验证）或刷新令牌',
            onTap: () => editXunlei(context, app),
          ),
          SwitchListTile.adaptive(
            value: app.xunleiAccount.enabled,
            onChanged: app.xunleiAccount.loggedIn
                ? (v) => app.setXunleiEnabled(v)
                : null,
            title: const Text('磁力优先使用迅雷云盘'),
            subtitle: const Text(
              '先提交到迅雷云盘离线下载，云端完成后播放；'
              '未登录、关闭或失败时自动回退 aria2',
            ),
            contentPadding: EdgeInsets.zero,
          ),
          _ActionRow(
            icon: Icons.folder_open_rounded,
            title: '磁力下载位置',
            subtitle: app.playerSettings.magnetDownloadDir.isEmpty
                ? '默认：应用数据目录/bt（点击自定义）'
                : app.playerSettings.magnetDownloadDir,
            onTap: () => pickMagnetDownloadDir(context, app),
          ),
        ],
      ),
    );
  }
}

/// B4 外提：设置「播放」页协同与媒体分组。
class _SyncMediaSection extends StatelessWidget {
  const _SyncMediaSection({required this.app});

  final AppState app;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return _Section(
      title: '协同与媒体',
      collapsible: true,
      initiallyExpanded: false,
      summary: Text(
        '多端同步：${app.syncSettings.lastSyncAt > 0 ? '已同步过' : '未同步'}'
        ' · 媒体服务器：${app.mediaServers.servers.length} 个'
        ' · 本地目录：${app.localMedia.dirs.length} 个',
        style: theme.textTheme.labelSmall?.copyWith(
          color: theme.colorScheme.onSurface.withValues(alpha: 0.45),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _ActionRow(
            icon: Icons.sync_rounded,
            title: '多端同步',
            subtitle: app.lanServer.running
                ? '局域网服务已开启（端口 ${app.lanServer.port}）'
                : 'WebDAV / 局域网同步历史、收藏与片头片尾',
            onTap: () => Navigator.of(
              context,
            ).push(MaterialPageRoute<void>(builder: (_) => const SyncPage())),
          ),
          _ActionRow(
            icon: Icons.download_outlined,
            title: '下载管理',
            subtitle: app.downloadManager.available
                ? 'aria2 · ${app.downloadManager.tasks.length} 个任务'
                : '浏览器版不支持 aria2 下载',
            onTap: app.downloadManager.available
                ? () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const DownloadsPage(),
                    ),
                  )
                : null,
          ),
          _ActionRow(
            icon: Icons.video_library_outlined,
            title: '媒体库',
            subtitle:
                'Emby / Jellyfin · 本地视频'
                '${app.mediaServers.servers.isEmpty ? '（未配置服务器）' : ''}',
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const MediaLibraryPage()),
            ),
          ),
        ],
      ),
    );
  }
}

/// B4 外提：设置「播放」页网络分组。
class _NetworkSection extends StatelessWidget {
  const _NetworkSection({required this.app});

  final AppState app;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return _Section(
      title: '网络',
      collapsible: true,
      initiallyExpanded: false,
      trailing: Text(
        app.proxy.valid ? '手动代理' : (app.proxy.followSystem ? '跟随系统' : '直连'),
        style: theme.textTheme.labelSmall,
      ),
      summary: Text(
        ProxyRuntime.instance.summary,
        style: theme.textTheme.labelSmall?.copyWith(
          color: theme.colorScheme.onSurface.withValues(alpha: 0.45),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _ActionRow(
            icon: Icons.vpn_lock_outlined,
            title: '网络代理',
            // 显示实际生效的上游：跟随系统代理时能看到解析到的地址。
            subtitle: ProxyRuntime.instance.summary,
            onTap: () => editProxy(context),
          ),
        ],
      ),
    );
  }
}

/// B4 外提：设置「播放」页字幕与弹幕分组。
class _SubtitleDanmakuSection extends StatelessWidget {
  const _SubtitleDanmakuSection({required this.app});

  final AppState app;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return _Section(
      title: '字幕与弹幕',
      collapsible: true,
      initiallyExpanded: false,
      trailing: Text(
        app.danmakuSettings.enabled ? '弹幕默认开' : '弹幕默认关',
        style: theme.textTheme.labelSmall,
      ),
      summary: Text(
        '弹幕：${app.danmakuSettings.enabled ? '开' : '关'}'
        ' · 字号 ${app.danmakuSettings.fontSize.toStringAsFixed(0)}'
        ' · assrt：${app.assrtToken.isEmpty ? '未配置' : '已配置'}',
        style: theme.textTheme.labelSmall?.copyWith(
          color: theme.colorScheme.onSurface.withValues(alpha: 0.45),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _ActionRow(
            icon: Icons.subtitles_outlined,
            title: 'assrt 字幕 token',
            subtitle: app.assrtToken.isEmpty
                ? '未配置（SubtitleCat 免 token，仍可在线搜字幕）'
                : '已配置（在线字幕会同时查 assrt 与 SubtitleCat）',
            onTap: () => editAssrtToken(context),
          ),
          _ActionRow(
            icon: Icons.link_rounded,
            title: '自定义字幕 API',
            subtitle: app.customSubtitleApis.trim().isEmpty
                ? '未配置；支持返回 JSON 列表或字幕文件的 URL 模板'
                : '已配置 ${customLineCount(app.customSubtitleApis)} 个接口',
            onTap: () => editSubtitleApis(context),
          ),
          SwitchListTile.adaptive(
            value: app.danmakuSettings.enabled,
            onChanged: (v) => app.setDanmakuSettings(
              app.danmakuSettings.copyWith(enabled: v),
            ),
            title: const Text('默认开启弹幕'),
            subtitle: const Text('优先使用已启用接口；未命中会自动扩大搜索'),
            contentPadding: EdgeInsets.zero,
          ),
          _ActionRow(
            icon: Icons.chat_bubble_outline_rounded,
            title: '弹幕样式',
            subtitle:
                '字号 ${app.danmakuSettings.fontSize.toStringAsFixed(0)} · '
                '${(app.danmakuSettings.regionRatio * 100).round()}% 屏 · '
                '透明度 ${(app.danmakuSettings.opacity * 100).round()}% · '
                '速度 ${app.danmakuSettings.speed.round()} · '
                '偏移 ${app.danmakuSettings.offset.toStringAsFixed(1)}s'
                '${app.danmakuSettings.blockWords.isEmpty ? '' : ' · 屏蔽 ${app.danmakuSettings.blockWords.length} 词'}',
            onTap: () => editDanmakuStyle(context),
          ),
          _ActionRow(
            icon: Icons.travel_explore_rounded,
            title: '弹幕接口',
            subtitle: danmakuEndpointsSubtitle(app.danmakuSettings),
            onTap: () => editDanmakuEndpoints(context),
          ),
        ],
      ),
    );
  }
}

/// B4 外提：设置「播放」页运行时组件分组（显示条件留在 build）。
class _RuntimeSection extends StatelessWidget {
  const _RuntimeSection({required this.isWindows});

  final bool isWindows;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return _Section(
      title: '运行时组件',
      collapsible: true,
      initiallyExpanded: false,
      trailing: Text(
        isWindows ? 'MPV / 字体可选 · Python / JVM / 加固壳已内置' : 'Python（内置）',
        style: theme.textTheme.labelSmall,
      ),
      summary: Text(
        isWindows
            ? 'Python / JVM / 加固壳随包内置；MPV 与标题字体仍可按需下载'
            : 'Python 3.12 随 APK 内置，PY 蜘蛛源可直接使用',
        style: theme.textTheme.labelSmall?.copyWith(
          color: theme.colorScheme.onSurface.withValues(alpha: 0.45),
        ),
      ),
      child: Column(
        children: [
          if (isWindows) ...[
            const _MpvExtensionTile(),
            const Divider(height: 24),
          ],
          _PythonRuntimeTile(),
          if (isWindows) ...[
            const Divider(height: 24),
            _JvmRuntimeTile(),
            const Divider(height: 24),
            _ArmBridgeTile(),
            const Divider(height: 24),
            AnimatedBuilder(
              animation: HeroFontService.instance,
              builder: (context, _) => _ActionRow(
                icon: Icons.font_download_outlined,
                title: '沉浸标题字体',
                subtitle: HeroFontService.instance.supported
                    ? '已安装 '
                          '${HeroFontService.instance.installedCount}/'
                          '${heroFontPacks.length} 个字体包'
                          ' · 按地区与类型自动匹配'
                    : '当前平台不支持运行时字体扩展',
                onTap: HeroFontService.instance.supported
                    ? () => _openHeroFonts(context)
                    : null,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// B4 外提：设置「播放」页性能分组（显示条件留在 build）。
class _PerformanceSection extends StatelessWidget {
  const _PerformanceSection({required this.app});

  final AppState app;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return _Section(
      title: '性能',
      collapsible: true,
      initiallyExpanded: false,
      trailing: Text(
        app.playerSettings.jsWorkerPool || app.playerSettings.keepSpiderHosts
            ? '已开启'
            : '默认',
        style: theme.textTheme.labelSmall,
      ),
      summary: Text(
        'JS 并行：${app.playerSettings.jsWorkerPool ? '开' : '关'}'
        ' · JVM 保温：${app.playerSettings.keepSpiderHosts ? '开' : '关'}',
        style: theme.textTheme.labelSmall?.copyWith(
          color: theme.colorScheme.onSurface.withValues(alpha: 0.45),
        ),
      ),
      child: Column(
        children: [
          SwitchListTile.adaptive(
            value: app.playerSettings.jsWorkerPool,
            onChanged: (v) => app.setPlayerSettings(
              app.playerSettings.copyWith(jsWorkerPool: v),
            ),
            title: const Text('JS 蜘蛛并行（实验）'),
            subtitle: const Text(
              '多 JS 源同时搜索 / 浏览时最多使用 3 个 QuickJS 执行器，'
              '避免所有请求排在一个 isolate 里；更占内存，默认关闭',
            ),
            contentPadding: EdgeInsets.zero,
          ),
          Text(
            '开启后每个执行器使用独立的脚本本地存储文件。'
            '如果某个 JS 源依赖 local 里的长期状态，切换开关后可能需要重新初始化一次。',
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
              height: 1.5,
            ),
          ),
          const Divider(height: 24),
          SwitchListTile.adaptive(
            value: app.playerSettings.keepSpiderHosts,
            onChanged: (v) => app.setPlayerSettings(
              app.playerSettings.copyWith(keepSpiderHosts: v),
            ),
            title: const Text('常驻 JVM 保温（实验）'),
            subtitle: const Text(
              '搜索 / 浏览结束后保留 JVM 取数进程 2 分钟，减少再次冷启动；'
              '更占内存，默认关闭',
            ),
            contentPadding: EdgeInsets.zero,
          ),
          const Divider(height: 24),
          _SpiderPoolSizeTile(app: app),
        ],
      ),
    );
  }
}

/// B4 外提：设置「安全」页隐私与快捷键分组（Boss 键入口，只搬运）。
class _PrivacySection extends StatelessWidget {
  const _PrivacySection({required this.app});

  final AppState app;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return _Section(
      title: '隐私与快捷键',
      collapsible: true,
      initiallyExpanded: false,
      trailing: Text(
        bossKeyLabel(app.playerSettings.bossKey),
        style: theme.textTheme.labelSmall,
      ),
      summary: Text(
        isBossKeySet(app.playerSettings.bossKey)
            ? '老板键 ${bossKeyLabel(app.playerSettings.bossKey)}：暂停并收进托盘'
            : '老板键未设置：不占用全局热键',
        style: theme.textTheme.labelSmall?.copyWith(
          color: theme.colorScheme.onSurface.withValues(alpha: 0.45),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _ActionRow(
            icon: Icons.keyboard_outlined,
            title: '老板键',
            subtitle: isBossKeySet(app.playerSettings.bossKey)
                ? '${bossKeyLabel(app.playerSettings.bossKey)}'
                      ' · 暂停视频并收进托盘；沉浸观影模式下不生效'
                : '未设置 · 默认不占用任何全局热键，点此选择组合',
            onTap: () => openBossKeySettings(context, app),
          ),
        ],
      ),
    );
  }
}

/// B4 外提：设置「安全」页关于分组。
class _AboutSection extends StatelessWidget {
  const _AboutSection({required this.app, required this.onCheckUpdates});

  final AppState app;
  final Future<void> Function(BuildContext) onCheckUpdates;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return _Section(
      title: '关于',
      // 关于是设置页唯一常驻展开的父分类（其余分类都必须可折叠）。
      collapsible: false,
      trailing: Text('v$kAppVersion', style: theme.textTheme.labelSmall),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: Image.asset(
                  'assets/images/app_icon.png',
                  width: 44,
                  height: 44,
                  fit: BoxFit.cover,
                  filterQuality: FilterQuality.medium,
                ),
              ),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '流光',
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                  ),
                  Text(
                    'v$kAppVersion · Flutter 轻量重构',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurface.withValues(
                        alpha: 0.70,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            '基于 TVBox / CatVod 生态的本地优先客户端。不提供、不分发任何影视内容，所有源由用户自行配置。'
            '请遵守所在地法律法规，仅用于个人学习与研究。',
            style: theme.textTheme.bodySmall?.copyWith(height: 1.6),
          ),
          const SizedBox(height: 8),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            title: const Text('启动时自动检查更新'),
            subtitle: const Text('仅检查流光新版本，关闭后仍可手动检查'),
            value: app.playerSettings.checkUpdatesOnStartup,
            onChanged: (value) => app.setPlayerSettings(
              app.playerSettings.copyWith(checkUpdatesOnStartup: value),
            ),
          ),
          _ActionRow(
            icon: Icons.system_update_alt_rounded,
            title: '检查更新',
            subtitle: '当前 v$kAppVersion · 有新版本会显示更新内容',
            onTap: () => onCheckUpdates(context),
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              FilledButton.tonalIcon(
                onPressed: () => launchUrl(
                  Uri.parse(
                    'https://github.com/Sunnnnnnnnnnnny/video-app-misatv',
                  ),
                ),
                icon: const Icon(Icons.open_in_new_rounded, size: 16),
                label: const Text('项目主页'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 设置「播放」页 Windows 视频渲染分组（上游 94b532f 选择性合并，
/// 仅 Windows 显示，条件留在 build）。默认全为现行为。
class _WindowsRenderSection extends StatelessWidget {
  const _WindowsRenderSection({required this.app});

  final AppState app;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final value = app.playerSettings.windowsRender;
    void update(WindowsRender v) =>
        app.setPlayerSettings(app.playerSettings.copyWith(windowsRender: v));
    return _Section(
      title: '视频渲染',
      collapsible: true,
      initiallyExpanded: false,
      trailing: Text(
        '${value.decoder.label} · ${value.limit.label}',
        style: theme.textTheme.labelSmall,
      ),
      summary: Text(
        'Windows 内置 MDK 播放器的解码与纹理选项，默认即现行为',
        style: theme.textTheme.labelSmall?.copyWith(
          color: theme.colorScheme.onSurface.withValues(alpha: 0.45),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('适用于 Windows 内置 MDK 播放器。更改解码或纹理选项后，请重启应用。'),
          const SizedBox(height: 16),
          DropdownButtonFormField<WindowsDecoder>(
            key: ValueKey(value.decoder),
            initialValue: value.decoder,
            isExpanded: true,
            decoration: const InputDecoration(labelText: '视频解码器'),
            items: [
              for (final item in WindowsDecoder.values)
                DropdownMenuItem(value: item, child: Text(item.label)),
            ],
            onChanged: (v) {
              if (v != null) update(value.copyWith(decoder: v));
            },
          ),
          const SizedBox(height: 16),
          DropdownButtonFormField<TextureLimit>(
            key: ValueKey(value.limit),
            initialValue: value.limit,
            isExpanded: true,
            decoration: const InputDecoration(labelText: '输出纹理尺寸'),
            items: [
              for (final item in TextureLimit.values)
                DropdownMenuItem(value: item, child: Text(item.label)),
            ],
            onChanged: (v) {
              if (v != null) update(value.copyWith(limit: v));
            },
          ),
          const SizedBox(height: 8),
          Text(
            '限制输出可降低显存占用，不改变片源。匹配窗口仅在开播时取尺寸，之后全屏可能变模糊。',
            style: theme.textTheme.bodySmall,
          ),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            title: const Text('复用未变化的纹理（实验性）'),
            subtitle: const Text('仅在两次取图间没有新渲染时跳过复制。出现画面异常时请关闭。'),
            value: value.reuse,
            onChanged: (v) => update(value.copyWith(reuse: v)),
          ),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            title: const Text('视频性能统计'),
            subtitle: const Text('点播时在播放诊断和本地日志中记录渲染、复制和界面耗时。下次播放生效。'),
            value: value.statistics,
            onChanged: (v) => update(value.copyWith(statistics: v)),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () => update(const WindowsRender()),
              child: const Text('恢复渲染默认值'),
            ),
          ),
        ],
      ),
    );
  }
}
