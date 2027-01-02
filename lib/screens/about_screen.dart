import 'dart:async';

import 'package:flutter/services.dart';
import '../i18n_text.dart';

import '../about_info.dart';
import '../i18n.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// 「关于」页：版本与手动检查更新、作者、GitHub / Gitee 仓库、Apache 2.0 开源协议、AI 协助声明与隐私说明。
/// 不做启动自动更新：只有用户点「检查更新」才会请求所选更新源（GitHub / Gitee）最新 Release。
class AboutScreen extends StatefulWidget {
  const AboutScreen({super.key});

  @override
  State<AboutScreen> createState() => _AboutScreenState();
}

class _AboutScreenState extends State<AboutScreen> with WidgetsBindingObserver {
  static const MethodChannel _ch = MethodChannel('chenglu/about');
  static const MethodChannel _upd = MethodChannel('chenglu/update');

  Map<String, dynamic> _u = <String, dynamic>{'state': 'idle'};
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    _poll?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    try {
      final r = await _upd.invokeMethod('status');
      if (mounted && r is Map) {
        setState(() => _u = Map<String, dynamic>.from(r));
      }
    } catch (_) {}
    _syncPoll();
  }

  void _syncPoll() {
    final st = _u['state']?.toString() ?? 'idle';
    if (st == 'checking' || st == 'downloading') {
      _poll ??= Timer.periodic(const Duration(milliseconds: 300), (_) => _refresh());
    } else {
      _poll?.cancel();
      _poll = null;
    }
  }

  Future<void> _check() async {
    final st = _u['state']?.toString() ?? 'idle';
    if (st == 'checking' || st == 'downloading') return;
    setState(() => _u = <String, dynamic>{..._u, 'state': 'checking', 'error': null});
    try {
      await _upd.invokeMethod('check');
    } catch (_) {}
    _syncPoll();
  }

  Future<void> _setSource(String src) async {
    final cur = _u['source']?.toString() ?? 'github';
    if (cur == src) return;
    final st = _u['state']?.toString() ?? 'idle';
    if (st == 'checking' || st == 'downloading') {
      _snack(tr('正在更新，请稍候再切换更新源'));
      return;
    }
    try {
      final r = await _upd.invokeMethod<Map>('setSource', <String, dynamic>{'source': src});
      if (r != null && r['ok'] != true) {
        _snack(r['error']?.toString() ?? tr('切换更新源失败'));
        return;
      }
    } catch (_) {
      _snack(tr('切换更新源失败'));
      return;
    }
    if (!mounted) return;
    setState(() => _u = <String, dynamic>{
          ..._u,
          'source': src,
          'state': 'idle',
          'latestVersion': '',
          'latestTag': '',
          'notes': '',
          'error': null,
        });
    await _refresh();
  }

  Future<void> _download() async {
    final st = _u['state']?.toString() ?? 'idle';
    if (st == 'downloading' || st == 'checking') return;
    try {
      final r = await _upd.invokeMethod<Map>('download');
      if (r != null && r['ok'] != true) {
        _snack(r['error']?.toString() ?? tr('无法开始下载'));
        await _refresh();
        return;
      }
    } catch (_) {}
    if (!mounted) return;
    setState(() => _u = <String, dynamic>{..._u, 'state': 'downloading', 'downloaded': 0});
    _syncPoll();
  }

  Future<void> _cancelDownload() async {
    try {
      await _upd.invokeMethod('cancelDownload');
    } catch (_) {}
    await _refresh();
  }

  Future<void> _install() async {
    try {
      final r = await _upd.invokeMethod<Map>('install');
      if (r == null || r['ok'] != true) {
        _snack(r?['error']?.toString() ?? tr('无法调起系统安装'));
        return;
      }
      if (r['needPermission'] == true) {
        _snack(tr('请先允许“安装未知应用”，返回后再点一次安装'));
      } else {
        _snack(tr('已打开系统安装界面，按提示完成安装'));
      }
    } catch (_) {
      _snack(tr('无法调起系统安装'));
    }
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), behavior: SnackBarBehavior.floating),
    );
  }

  Future<void> _openUrl(BuildContext context, String url) async {
    try {
      final res = await _ch.invokeMethod<Map>('openUrl', <String, dynamic>{'url': url});
      if (res != null && res['ok'] == true) return;
    } catch (_) {}
    // 无法唤起系统浏览器时退回复制链接，保证信息可用。
    try {
      await Clipboard.setData(ClipboardData(text: url));
    } catch (_) {}
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(tr('未能打开链接，已复制到剪贴板：$url', en: 'Could not open link; copied to clipboard: $url'), maxLines: 3, overflow: TextOverflow.ellipsis),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _copy(BuildContext context, String text, String label) async {
    try {
      await Clipboard.setData(ClipboardData(text: text));
    } catch (_) {}
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(tr('$label 已复制', en: '$label copied')),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(milliseconds: 1400),
      ),
    );
  }

  String _mb(num? bytes) {
    final b = (bytes ?? 0).toDouble();
    if (b <= 0) return '0 MB';
    return '${(b / 1048576).toStringAsFixed(1)} MB';
  }

  Widget _updateBody() {
    final st = _u['state']?.toString() ?? 'idle';
    final src = _u['source']?.toString() ?? 'github';
    final srcName = src == 'gitee' ? 'Gitee' : 'GitHub';
    final latest = _u['latestVersion']?.toString() ?? '';
    final err = _u['error']?.toString() ?? '';
    final size = (_u['apkSize'] as num?)?.toDouble() ?? 0;
    final got = (_u['downloaded'] as num?)?.toDouble() ?? 0;
    final prog = ((_u['progress'] as num?)?.toDouble() ?? 0).clamp(0.0, 1.0);
    if (st == 'checking') {
      return Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Row(
          children: [
            SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.blue600)),
            const SizedBox(width: 8),
            Text(tr('正在检查 $srcName 最新版本…', en: 'Checking $srcName for the latest version…'), style: TextStyle(fontSize: 11.4, color: AppColors.inkSoft)),
          ],
        ),
      );
    }
    if (st == 'uptodate') {
      return Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Row(
          children: [
            Icon(Icons.verified_rounded, size: 15, color: AppColors.blue600),
            const SizedBox(width: 6),
            Expanded(child: Text(tr(
              '已是最新版本 v${_u['currentVersion'] ?? AboutInfo.version}',
              en: 'Up to date · v${_u['currentVersion'] ?? AboutInfo.version}',
            ), style: TextStyle(fontSize: 11.4, fontWeight: FontWeight.w600, color: AppColors.inkSoft))),
          ],
        ),
      );
    }
    if (st == 'available') {
      final notes = (_u['notes']?.toString() ?? '').trim();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
            decoration: BoxDecoration(
              color: AppColors.sky50,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.sky150),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tr('发现新版本 v$latest', en: 'New version v$latest available'), style: TextStyle(fontSize: 12.4, fontWeight: FontWeight.w800, color: AppColors.blue800)),
                if (notes.isNotEmpty) ...[
                  const SizedBox(height: 5),
                  Text(
                    notes.length > 300 ? '${notes.substring(0, 300)}…' : notes,
                    style: TextStyle(fontSize: 10.8, color: AppColors.inkSoft, height: 1.45),
                  ),
                ],
                const SizedBox(height: 5),
                Text(
                  tr(
                    size > 0 ? '来源 $srcName · 安装包 ${_mb(size)}' : '来源 $srcName',
                    en: size > 0 ? 'Source: $srcName · Package ${_mb(size)}' : 'Source: $srcName',
                  ),
                  style: TextStyle(fontSize: 10.4, color: AppColors.muted),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: _UpdateButton(
              icon: Icons.download_rounded,
              label: tr('下载更新 v$latest', en: 'Download Update v$latest'),
              highlight: true,
              onTap: _download,
            ),
          ),
        ],
      );
    }
    if (st == 'downloading') {
      final pct = (prog * 100).round();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(100),
            child: LinearProgressIndicator(
              value: prog,
              minHeight: 7,
              backgroundColor: AppColors.sky100,
              color: AppColors.blue600,
            ),
          ),
          const SizedBox(height: 7),
          Row(
            children: [
              Expanded(
                child: Text(
                  tr(
                    size > 0
                        ? '正在从 $srcName 下载 v$latest · $pct% · ${_mb(got)} / ${_mb(size)}'
                        : '正在从 $srcName 下载 v$latest · ${_mb(got)}',
                    en: size > 0
                        ? 'Downloading v$latest from $srcName · $pct% · ${_mb(got)} / ${_mb(size)}'
                        : 'Downloading v$latest from $srcName · ${_mb(got)}',
                  ),
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.inkSoft),
                ),
              ),
              TextButton(
                onPressed: _cancelDownload,
                style: TextButton.styleFrom(
                  minimumSize: const Size(0, 28),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: Text(tr('取消'), style: TextStyle(fontSize: 11.2, fontWeight: FontWeight.w700, color: AppColors.blue700)),
              ),
            ],
          ),
        ],
      );
    }
    if (st == 'downloaded') {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
            decoration: BoxDecoration(
              color: AppColors.sky50,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.sky150),
            ),
            child: Row(
              children: [
                Icon(Icons.task_alt_rounded, size: 16, color: AppColors.blue700),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    tr(
                      latest.isEmpty ? '新版本安装包已下载' : '新版本 v$latest 安装包已下载（${_mb(size) != '0 MB' ? _mb(size) : _mb(got)}）',
                      en: latest.isEmpty ? 'New version package downloaded' : 'New version v$latest downloaded (${_mb(size) != '0 MB' ? _mb(size) : _mb(got)})',
                    ),
                    style: TextStyle(fontSize: 11.6, fontWeight: FontWeight.w700, color: AppColors.blue800, height: 1.35),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: _UpdateButton(
              icon: Icons.install_mobile_rounded,
              label: latest.isEmpty ? tr('安装') : tr('安装 v$latest', en: 'Install v$latest'),
              highlight: true,
              onTap: _install,
            ),
          ),
        ],
      );
    }
    if (st == 'error') {
      return Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.error_outline_rounded, size: 15, color: AppColors.blue700),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                err.isEmpty ? tr('检查更新失败，请稍后再试') : tr('检查更新失败：$err', en: 'Update check failed: $err'),
                style: TextStyle(fontSize: 11.4, color: AppColors.inkSoft, height: 1.4),
              ),
            ),
          ],
        ),
      );
    }
    return const SizedBox.shrink();
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppThemeController.instance;
    final dark = theme.isDark;
    final st = _u['state']?.toString() ?? 'idle';
    final curVer = _u['currentVersion']?.toString() ?? AboutInfo.version;
    final src = _u['source']?.toString() ?? 'github';
    final srcName = src == 'gitee' ? 'Gitee' : 'GitHub';
    final updating = st == 'checking' || st == 'downloading';
    return AnimatedBuilder(
      animation: Listenable.merge(<Listenable>[theme, AppLanguageController.instance]),
      builder: (context, _) {
        final en = AppLanguageController.instance.isEnglish;
        return Scaffold(
          backgroundColor: AppColors.canvasTop,
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            surfaceTintColor: Colors.transparent,
            elevation: 0,
            leading: IconButton(
              icon: Icon(Icons.arrow_back_rounded, color: AppColors.ink),
              onPressed: () => Navigator.of(context).pop(),
              tooltip: tr('返回'),
            ),
            title: Text(tr('关于声镜'), style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppColors.ink)),
          ),
          body: Container(
            decoration: BoxDecoration(gradient: AppColors.canvasGradient),
            child: SafeArea(
              top: false,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 34),
                physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
                children: [
                  _HeroCard(dark: dark),
                  const SizedBox(height: 14),
                  _SectionCard(
                    icon: Icons.system_update_rounded,
                    title: tr('版本与更新'),
                    subtitle: 'Version & Update',
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(tr('当前版本 v$curVer', en: 'Current version v$curVer'), style: TextStyle(fontSize: 13.4, fontWeight: FontWeight.w800, color: AppColors.ink)),
                                  const SizedBox(height: 2),
                                  Text(tr('不自动更新；点击右侧按钮检查 $srcName 最新版本', en: 'No automatic updates; tap the button to check the latest version on $srcName'), style: TextStyle(fontSize: 10.6, color: AppColors.muted, height: 1.35)),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            _UpdateButton(
                              icon: Icons.refresh_rounded,
                              label: st == 'checking' ? tr('检查中…') : tr('检查更新'),
                              highlight: false,
                              onTap: _check,
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Text(tr('更新源'), style: TextStyle(fontSize: 11.2, fontWeight: FontWeight.w700, color: AppColors.inkSoft)),
                            const SizedBox(width: 8),
                            Expanded(
                              child: _UpdateSourceSwitch(
                                source: src,
                                enabled: !updating,
                                onChanged: _setSource,
                              ),
                            ),
                          ],
                        ),
                        _updateBody(),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  _SectionCard(
                    icon: Icons.person_rounded,
                    title: tr('作者'),
                    subtitle: 'Author',
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              width: 48,
                              height: 48,
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                  colors: [AppColors.blue600, AppColors.blue700],
                                ),
                                borderRadius: BorderRadius.circular(16),
                              ),
                              child: const Icon(Icons.graphic_eq_rounded, size: 25, color: Colors.white),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(AboutInfo.author, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.ink)),
                                  const SizedBox(height: 3),
                                  Text('GitHub ${AboutInfo.authorHandle}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.blue700)),
                                ],
                              ),
                            ),
                            _MiniAction(
                              icon: Icons.copy_rounded,
                              tooltip: tr('复制署名'),
                              onTap: () => _copy(context, AboutInfo.copyrightLine, tr('版权署名', en: 'Copyright credit')),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
                          decoration: BoxDecoration(
                            color: AppColors.sky50,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: AppColors.line),
                          ),
                          child: SelectableText(
                            AboutInfo.copyrightLine,
                            style: TextStyle(fontSize: 10.8, fontWeight: FontWeight.w600, color: AppColors.inkSoft, height: 1.35, fontFeatures: const [FontFeature.tabularFigures()]),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  _SectionCard(
                    icon: Icons.code_rounded,
                    title: tr('开源仓库'),
                    subtitle: 'Open Source Repository',
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () => _openUrl(context, AboutInfo.repoUrl),
                          child: Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
                            decoration: BoxDecoration(
                              color: AppColors.sky50,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: AppColors.sky150),
                            ),
                            child: Row(
                              children: [
                                Icon(Icons.link_rounded, size: 17, color: AppColors.blue700),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    AboutInfo.repoUrl,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 11.6, fontWeight: FontWeight.w700, color: AppColors.blue800, height: 1.35),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Icon(Icons.open_in_new_rounded, size: 16, color: AppColors.blue700),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        for (final line in (en ? AboutInfo.repoHighlightsEn : AboutInfo.repoHighlights))
                          Padding(
                            padding: const EdgeInsets.only(bottom: 5),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: Container(width: 4, height: 4, decoration: BoxDecoration(color: AppColors.blue600, shape: BoxShape.circle)),
                                ),
                                const SizedBox(width: 7),
                                Expanded(child: Text(line, style: TextStyle(fontSize: 11.4, color: AppColors.inkSoft, height: 1.4))),
                              ],
                            ),
                          ),
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            _ActionChipButton(
                              icon: Icons.open_in_new_rounded,
                              label: tr('打开 GitHub 仓库'),
                              primary: true,
                              onTap: () => _openUrl(context, AboutInfo.repoUrl),
                            ),
                            _ActionChipButton(
                              icon: Icons.public_rounded,
                              label: tr('打开 Gitee 仓库'),
                              onTap: () => _openUrl(context, AboutInfo.giteeRepoUrl),
                            ),
                            _ActionChipButton(
                              icon: Icons.copy_rounded,
                              label: tr('复制仓库链接'),
                              onTap: () => _copy(context, AboutInfo.repoUrl, tr('仓库链接', en: 'Repository link')),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  _SectionCard(
                    icon: Icons.balance_rounded,
                    title: tr('开源协议'),
                    subtitle: 'Open Source License',
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                              decoration: BoxDecoration(
                                color: AppColors.blue600.withValues(alpha: dark ? 0.22 : 0.10),
                                borderRadius: BorderRadius.circular(100),
                                border: Border.all(color: AppColors.blue600.withValues(alpha: 0.28)),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.verified_rounded, size: 13, color: AppColors.blue700),
                                  const SizedBox(width: 5),
                                  Text(AboutInfo.licenseName, style: TextStyle(fontSize: 11.2, fontWeight: FontWeight.w800, color: AppColors.blue800)),
                                ],
                              ),
                            ),
                            const Spacer(),
                            Text('Copyright © 2026', style: TextStyle(fontSize: 10.2, fontWeight: FontWeight.w600, color: AppColors.muted)),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Text(
                          tr('本项目采用 Apache License 2.0 开源：允许个人与商业使用、修改和分发，包含明确的专利授权条款；再分发时请保留 LICENSE、NOTICE 与版权声明，并在修改过的文件中注明变更。'),
                          style: TextStyle(fontSize: 11.6, color: AppColors.inkSoft, height: 1.5),
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: _ActionChipButton(
                                icon: Icons.description_outlined,
                                label: tr('查看 LICENSE'),
                                primary: true,
                                onTap: () => _openUrl(context, AboutInfo.repoLicenseUrl),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: _ActionChipButton(
                                icon: Icons.public_rounded,
                                label: tr('Apache 2.0 全文'),
                                onTap: () => _openUrl(context, AboutInfo.licenseUrl),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  _SectionCard(
                    icon: Icons.auto_awesome_rounded,
                    title: tr('AI 协助声明'),
                    subtitle: 'AI Assistance',
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(en ? AboutInfo.aiStatementShortEn : AboutInfo.aiStatementShort, style: TextStyle(fontSize: 11.6, color: AppColors.inkSoft, height: 1.5)),
                        if (!en) ...[
                          const SizedBox(height: 8),
                          Text(AboutInfo.aiStatementShortEn, style: TextStyle(fontSize: 10.6, color: AppColors.muted, height: 1.45, fontStyle: FontStyle.italic)),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  _SectionCard(
                    icon: Icons.lock_rounded,
                    title: tr('隐私与离线'),
                    subtitle: 'Privacy & Offline',
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(en ? AboutInfo.privacyTextEn : AboutInfo.privacyText, style: TextStyle(fontSize: 11.6, color: AppColors.inkSoft, height: 1.5)),
                        if (!en) ...[
                          const SizedBox(height: 8),
                          Text(AboutInfo.privacyTextEn, style: TextStyle(fontSize: 10.6, color: AppColors.muted, height: 1.45, fontStyle: FontStyle.italic)),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  _SectionCard(
                    icon: Icons.inventory_2_rounded,
                    title: tr('第三方组件'),
                    subtitle: 'Third-Party Components',
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (var i = 0; i < (en ? AboutInfo.thirdPartyComponentsEn : AboutInfo.thirdPartyComponents).length; i++) ...[
                          _ThirdPartyRow(
                            name: (en ? AboutInfo.thirdPartyComponentsEn : AboutInfo.thirdPartyComponents)[i]['name']!,
                            desc: (en ? AboutInfo.thirdPartyComponentsEn : AboutInfo.thirdPartyComponents)[i]['desc']!,
                          ),
                          if (i < (en ? AboutInfo.thirdPartyComponentsEn : AboutInfo.thirdPartyComponents).length - 1) const SizedBox(height: 8),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  Center(
                    child: Column(
                      children: [
                        Text(en ? 'VoiceMirror ${AboutInfo.version}' : '${AboutInfo.appName} · ${AboutInfo.appNameEn}  ${AboutInfo.version}', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppColors.muted)),
                        const SizedBox(height: 3),
                        Text('Built with Flutter · On-device DSP', style: TextStyle(fontSize: 9.8, fontWeight: FontWeight.w600, color: AppColors.mutedLight, letterSpacing: 0.3)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _HeroCard extends StatelessWidget {
  final bool dark;
  const _HeroCard({required this.dark});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(26),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color.lerp(AppColors.blue600, Colors.white, 0.20)!, AppColors.blue600, AppColors.blue700],
        ),
        boxShadow: [BoxShadow(color: AppColors.blue700.withValues(alpha: 0.25), blurRadius: 24, offset: const Offset(0, 12))],
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          Positioned(
            right: -28,
            top: -34,
            child: Container(width: 136, height: 136, decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.white.withValues(alpha: 0.10))),
          ),
          Positioned(
            right: 46,
            bottom: -52,
            child: Container(width: 108, height: 108, decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.white.withValues(alpha: 0.07))),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(17, 18, 17, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    BrandMark(size: 58),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(tr('声镜'), style: TextStyle(fontSize: 25, fontWeight: FontWeight.w900, color: Colors.white, height: 1.1, letterSpacing: 1.2)),
                          const SizedBox(height: 3),
                          Text(
                            AppLanguageController.instance.isEnglish
                                ? AboutInfo.taglineEn
                                : '${AboutInfo.appNameEn} · ${AboutInfo.tagline}',
                            style: TextStyle(fontSize: 10.4, fontWeight: FontWeight.w600, color: Colors.white.withValues(alpha: 0.86), letterSpacing: 0.3),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 7,
                  runSpacing: 7,
                  children: [
                    _HeroPill(icon: Icons.tag_rounded, label: 'v${AboutInfo.version}'),
                    _HeroPill(icon: Icons.wifi_off_rounded, label: tr('离线 · 不上传')),
                    _HeroPill(icon: Icons.balance_rounded, label: 'Apache 2.0'),
                    _HeroPill(icon: Icons.android_rounded, label: 'Android 8.0+'),
                  ],
                ),
                if (!AppLanguageController.instance.isEnglish) ...[
                  const SizedBox(height: 12),
                  Text(
                    AboutInfo.taglineEn,
                    style: TextStyle(fontSize: 10.4, fontWeight: FontWeight.w600, color: Colors.white.withValues(alpha: 0.78), height: 1.35),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _HeroPill extends StatelessWidget {
  final IconData icon;
  final String label;
  const _HeroPill({required this.icon, required this.label});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(100),
        border: Border.all(color: Colors.white.withValues(alpha: 0.22)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: Colors.white),
          const SizedBox(width: 4),
          Text(label, style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: Colors.white)),
        ],
      ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final Widget child;
  const _SectionCard({required this.icon, required this.title, required this.subtitle, required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 13, 14, 14),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.line),
        boxShadow: AppShadows.soft,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(color: AppColors.sky100, borderRadius: BorderRadius.circular(11)),
                child: Icon(icon, size: 17, color: AppColors.blue700),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: AppColors.ink, height: 1.2)),
                    if (!AppLanguageController.instance.isEnglish) ...[
                      const SizedBox(height: 1),
                      Text(subtitle, style: TextStyle(fontSize: 9.8, fontWeight: FontWeight.w600, color: AppColors.mutedLight, letterSpacing: 0.2)),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 11),
          child,
        ],
      ),
    );
  }
}

class _ActionChipButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool primary;
  const _ActionChipButton({required this.icon, required this.label, required this.onTap, this.primary = false});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: primary ? AppColors.blue600 : AppColors.sky50,
      borderRadius: BorderRadius.circular(13),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(13),
            border: Border.all(color: primary ? AppColors.blue600 : AppColors.line),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 15, color: primary ? Colors.white : AppColors.blue700),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.2, fontWeight: FontWeight.w700, color: primary ? Colors.white : AppColors.blue800),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _UpdateSourceSwitch extends StatelessWidget {
  final String source;
  final bool enabled;
  final ValueChanged<String> onChanged;
  const _UpdateSourceSwitch({required this.source, required this.enabled, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: enabled ? 1 : 0.55,
      child: Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: AppColors.sky50,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppColors.sky150),
        ),
        child: Row(
          children: [
            Expanded(
              child: _SourceTab(
                icon: Icons.code_rounded,
                label: 'GitHub',
                selected: source == 'github',
                enabled: enabled,
                onTap: () => onChanged('github'),
              ),
            ),
            const SizedBox(width: 3),
            Expanded(
              child: _SourceTab(
                icon: Icons.public_rounded,
                label: 'Gitee',
                selected: source == 'gitee',
                enabled: enabled,
                onTap: () => onChanged('gitee'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SourceTab extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;
  const _SourceTab({required this.icon, required this.label, required this.selected, required this.enabled, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: enabled ? onTap : null,
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 170),
        height: 34,
        decoration: BoxDecoration(
          color: selected ? AppColors.white : Colors.transparent,
          borderRadius: BorderRadius.circular(11),
          boxShadow: selected ? AppShadows.soft : null,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 14, color: selected ? AppColors.blue700 : AppColors.muted),
            const SizedBox(width: 5),
            Text(label, style: TextStyle(fontSize: 11.4, fontWeight: FontWeight.w700, color: selected ? AppColors.blue800 : AppColors.muted)),
          ],
        ),
      ),
    );
  }
}

class _UpdateButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool highlight;
  const _UpdateButton({required this.icon, required this.label, required this.onTap, this.highlight = false});

  @override
  Widget build(BuildContext context) {
    final fg = highlight ? Colors.white : AppColors.blue700;
    return Material(
      color: highlight ? AppColors.blue600 : AppColors.sky50,
      borderRadius: BorderRadius.circular(13),
      clipBehavior: Clip.antiAlias,
      elevation: highlight ? 2 : 0,
      shadowColor: AppColors.blue700.withValues(alpha: 0.45),
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: EdgeInsets.symmetric(horizontal: highlight ? 14 : 10, vertical: highlight ? 11 : 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(13),
            border: Border.all(color: highlight ? AppColors.blue600 : AppColors.line),
          ),
          child: Row(
            mainAxisSize: highlight ? MainAxisSize.max : MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 15, color: fg),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.4, fontWeight: FontWeight.w800, color: highlight ? Colors.white : AppColors.blue800),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MiniAction extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  const _MiniAction({required this.icon, required this.tooltip, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: AppColors.sky50,
        borderRadius: BorderRadius.circular(11),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            width: 36,
            height: 36,
            child: Icon(icon, size: 17, color: AppColors.blue700),
          ),
        ),
      ),
    );
  }
}

class _ThirdPartyRow extends StatelessWidget {
  final String name;
  final String desc;
  const _ThirdPartyRow({required this.name, required this.desc});

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Container(width: 5, height: 5, decoration: BoxDecoration(color: AppColors.blue600, shape: BoxShape.circle)),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(name, style: TextStyle(fontSize: 11.8, fontWeight: FontWeight.w800, color: AppColors.ink)),
              const SizedBox(height: 2),
              Text(desc, style: TextStyle(fontSize: 10.8, color: AppColors.muted, height: 1.42)),
            ],
          ),
        ),
      ],
    );
  }
}