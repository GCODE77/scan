import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:ota_update/ota_update.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import 'play_build.dart';
import 'pre_update_guard.dart';
import 'theme.dart';

const kCopyright = '© 2026 GLORY KIM. All rights reserved.';
const _releasesPage = 'https://github.com/GCODE77/scan/releases/latest';

/// 다른 사람에게 알려 줄 앱 받는 곳. 누르면 최신 APK 가 바로 내려받아진다.
/// (릴리스에 올리는 파일 이름이 늘 BookScan.apk 여야 이 주소가 맞는다)
const kAppLink = 'https://github.com/GCODE77/scan/releases/latest/download/BookScan.apk';

/// 새 버전 정보
class Release {
  Release(this.version, this.notes, this.apkUrl);

  final String version;
  final String notes;
  final String apkUrl;
}

/// GitHub 최신 릴리스를 확인하고, 새 버전이 있으면 알려서 받아 설치하게 한다.
class Updater {
  static const _api = 'https://api.github.com/repos/GCODE77/scan/releases/latest';

  static Future<String> currentVersion() async => (await PackageInfo.fromPlatform()).version;

  /// 이 앱을 다른 사람에게 소개하고 받을 곳(GitHub 최신 릴리스)을 보낸다. 카카오톡·문자·메일 등 공유 창이 열린다.
  static Future<void> shareApp() async {
    final v = await currentVersion();
    // 공유 창과 받는 쪽에 앱 아이콘이 보이도록 아이콘 그림을 같이 보낸다. 실패하면 글만 보낸다.
    final files = <XFile>[];
    try {
      final data = await rootBundle.load('assets/icon/icon_full.png');
      final dir = await getTemporaryDirectory();
      final f = File('${dir.path}/BookScan_icon.png');
      await f.writeAsBytes(data.buffer.asUint8List(), flush: true);
      files.add(XFile(f.path, mimeType: 'image/png'));
    } catch (e) {
      debugPrint('아이콘 준비 실패: $e');
    }
    await SharePlus.instance.share(ShareParams(
      files: files.isEmpty ? null : files,
      subject: '북스캔 앱 소개',
      text: '북스캔 v$v — 휴대폰으로 책·문서 스캔\n'
          '\n'
          '책이나 서류를 찍으면 스캐너로 스캔한 것처럼 반듯하게 펴 주는 안드로이드 앱이에요.\n'
          '• 연속 촬영, 굴곡·양면 자동 펴기, 윤곽 수정(확대·자석)\n'
          '• 한국어·영어 글자 인식(OCR), 검색되는 PDF\n'
          '• PDF·JPG·PNG·TXT·워드·긴 사진으로 한 번에 저장·공유\n'
          '• 빛반사·그림자·기울기 보정, 배경 제거, 영역 자르기\n'
          '• 모든 처리는 폰 안에서 (오프라인), 새 버전은 앱이 알려 줘요\n'
          '\n'
          '받기: $kAppLink\n'
          '(설치할 때 "출처를 알 수 없는 앱 설치 허용"이 필요해요)',
    ));
  }

  /// GitHub 최신 릴리스 (확인 실패면 null)
  static Future<Release?> latest() async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final req = await client.getUrl(Uri.parse(_api));
      req.headers.set('Accept', 'application/vnd.github+json');
      final res = await req.close();
      if (res.statusCode != 200) return null;
      final j = jsonDecode(await res.transform(utf8.decoder).join()) as Map<String, dynamic>;
      final apk = (j['assets'] as List)
          .cast<Map<String, dynamic>>()
          .firstWhere((a) => (a['name'] as String).endsWith('.apk'), orElse: () => {});
      final url = apk['browser_download_url'] as String?;
      if (url == null) return null;
      return Release((j['tag_name'] as String).replaceFirst('v', ''), (j['body'] as String?) ?? '', url);
    } catch (e) {
      debugPrint('업데이트 확인 실패: $e');
      return null;
    } finally {
      client.close();
    }
  }

  static bool isNewer(String a, String b) {
    List<int> parse(String v) => v.split('.').map((x) => int.tryParse(x) ?? 0).toList();
    final x = parse(a), y = parse(b);
    for (var i = 0; i < 3; i++) {
      final p = i < x.length ? x[i] : 0, q = i < y.length ? y[i] : 0;
      if (p != q) return p > q;
    }
    return false;
  }

  /// 업데이트를 시도한 버전 기록 (다시 켰을 때 설치됐는지 확인용)
  static Future<File> _attemptFile() async =>
      File('${(await getApplicationSupportDirectory()).path}/update_attempt.txt');

  static Future<void> _markAttempt(String version) async => (await _attemptFile()).writeAsString(version);

  /// 새 버전이 있으면 알림 창. [manual]이면 최신일 때·실패할 때도 알려 준다.
  static Future<void> checkAndPrompt(BuildContext context, {bool manual = false}) async {
    final current = await currentVersion();
    final rel = await latest();
    if (!context.mounted) return;

    // 지난번에 업데이트를 눌렀는데 아직 옛 버전이면: 앱 안 설치가 끝나지 않은 것 → 웹에서 받기를 먼저 권한다
    final f = await _attemptFile();
    final attempted = await f.exists() ? (await f.readAsString()).trim() : null;
    if (attempted != null && !isNewer(attempted, current)) await f.delete(); // 설치 성공
    final failedBefore = attempted != null && isNewer(attempted, current);
    if (!context.mounted) return;
    if (rel != null && failedBefore && isNewer(rel.version, current)) {
      await _failedDialog(context, current, rel);
      return;
    }

    if (rel == null || !isNewer(rel.version, current)) {
      if (manual) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(rel == null ? '업데이트를 확인하지 못했습니다 (인터넷 연결 확인)' : '최신 버전입니다 (v$current)')));
      }
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        icon: const Icon(Icons.system_update_rounded, color: AppColors.accent, size: 36),
        title: Text('새 버전 v${rel.version}'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('지금 버전 v$current → 새 버전 v${rel.version}',
                style: const TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
            Text(rel.notes.isEmpty ? '새 버전이 나왔습니다.' : rel.notes,
                style: const TextStyle(color: AppColors.muted, height: 1.5)),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('나중에')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('업데이트')),
        ],
      ),
    );
    if (ok == true && context.mounted) {
      await _markAttempt(rel.version);
      if (!context.mounted) return;
      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (_) => _DownloadDialog(rel: rel),
      );
    }
  }

  /// 지난 업데이트가 설치되지 않았을 때
  static Future<void> _failedDialog(BuildContext context, String current, Release rel) async {
    final choice = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        icon: const Icon(Icons.info_outline_rounded, color: Colors.orangeAccent, size: 36),
        title: const Text('업데이트가 설치되지 않았어요'),
        content: Text(
          '지금 버전은 v$current 입니다. (새 버전 v${rel.version})\n\n'
          '앱 안에서 설치가 끝나지 않았습니다. 아래 "웹에서 받아 설치"를 누르면 '
          '브라우저에서 BookScan.apk를 받습니다. 받은 파일을 열어 설치해 주세요.',
          style: const TextStyle(height: 1.5),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, 'later'), child: const Text('나중에')),
          TextButton(onPressed: () => Navigator.pop(d, 'retry'), child: const Text('앱에서 다시')),
          FilledButton(onPressed: () => Navigator.pop(d, 'web'), child: const Text('웹에서 받아 설치')),
        ],
      ),
    );
    if (choice == 'web') {
      await launchUrl(Uri.parse(rel.apkUrl), mode: LaunchMode.externalApplication);
    } else if (choice == 'retry' && context.mounted) {
      showDialog(context: context, barrierDismissible: false, builder: (_) => _DownloadDialog(rel: rel));
    }
  }

  /// 앱 정보: 버전, 저작권, 업데이트 확인
  static Future<void> showAbout(BuildContext context, {VoidCallback? onDocsChanged}) async {
    final current = await currentVersion();
    if (!context.mounted) return;
    showDialog(
      context: context,
      builder: (d) => AlertDialog(
        icon: const AppLogo(size: 64),
        title: const Text('북스캔'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          // 숨은 메뉴: 버전 글자를 길게 누르면 업데이트 전 문서로 되돌리기
          GestureDetector(
            onLongPress: () async {
              Navigator.pop(d);
              if (await PreUpdateGuard.restoreFlow(context)) onDocsChanged?.call();
            },
            child: Text('버전 v$current', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          ),
          const SizedBox(height: 6),
          const Text('책을 스캐너처럼 · 굴곡 펴기 · 한국어·영어 OCR',
              textAlign: TextAlign.center, style: TextStyle(color: AppColors.muted)),
          const SizedBox(height: 18),
          const Text(kCopyright, style: TextStyle(color: AppColors.muted, fontSize: 12)),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('닫기')),
          if (githubShareEnabled())
            OutlinedButton.icon(
              icon: const Icon(Icons.ios_share_rounded, size: 20),
              label: const Text('앱 공유'),
              onPressed: shareApp,
            ),
          if (selfUpdateEnabled())
            FilledButton.icon(
              icon: const Icon(Icons.system_update_rounded, size: 20),
              label: const Text('업데이트 확인'),
              onPressed: () {
                Navigator.pop(d);
                checkAndPrompt(context, manual: true);
              },
            ),
        ],
      ),
    );
  }
}

/// 내려받기 진행률 → 시스템 설치 화면. 실패하면 이유와 다른 방법을 알려 준다.
class _DownloadDialog extends StatefulWidget {
  const _DownloadDialog({required this.rel});

  final Release rel;

  @override
  State<_DownloadDialog> createState() => _DownloadDialogState();
}

class _DownloadDialogState extends State<_DownloadDialog> {
  double? _progress;
  bool _installing = false;
  String? _error;
  bool _needPermission = false;

  @override
  void initState() {
    super.initState();
    _start();
  }

  void _start() {
    setState(() {
      _progress = null;
      _installing = false;
      _error = null;
      _needPermission = false;
    });
    try {
      OtaUpdate()
          // 안드로이드 공식 설치 방식: 설치 결과(성공/실패)를 받을 수 있다
          .execute(widget.rel.apkUrl,
              destinationFilename: 'BookScan-${widget.rel.version}.apk', usePackageInstaller: true)
          .listen(
        (e) {
          if (!mounted) return;
          switch (e.status) {
            case OtaStatus.DOWNLOADING:
              setState(() => _progress = (double.tryParse(e.value ?? '') ?? 0) / 100);
            case OtaStatus.INSTALLING:
              setState(() => _installing = true);
            case OtaStatus.INSTALLATION_DONE:
              // 설치가 끝나면 시스템이 앱을 다시 시작한다
              setState(() => _installing = true);
            case OtaStatus.PERMISSION_NOT_GRANTED_ERROR:
              setState(() {
                _needPermission = true;
                _error = '앱 설치 권한이 필요합니다.\n\n휴대폰 설정 → 애플리케이션 → 북스캔 → '
                    '"출처를 알 수 없는 앱 설치"를 허용한 뒤 다시 시도를 눌러 주세요.';
              });
            default:
              setState(() => _error = '앱 안에서 설치하지 못했습니다 (${e.status.name}).\n'
                  '"웹에서 받기"로 내려받아 설치해 주세요.');
          }
        },
        onError: (e) {
          if (mounted) setState(() => _error = '내려받기 실패: $e');
        },
      );
    } catch (e) {
      setState(() => _error = '내려받기 실패: $e');
    }
  }

  Future<void> _openWeb() async {
    // APK를 바로 내려받는 주소 (안 되면 릴리스 페이지)
    final ok = await launchUrl(Uri.parse(widget.rel.apkUrl), mode: LaunchMode.externalApplication);
    if (!ok) await launchUrl(Uri.parse(_releasesPage), mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final String title;
    final Widget body;
    if (_error != null) {
      title = '업데이트하지 못했습니다';
      body = Text(_error!, style: const TextStyle(height: 1.5));
    } else if (_installing) {
      title = '설치 화면에서 \'업데이트\'를 눌러 주세요';
      body = const Text(
        '설치 화면이 보이지 않거나 설치가 취소되었다면\n'
        '"다시 시도" 또는 "웹에서 받기"를 눌러 주세요.\n\n'
        '처음이면 "출처를 알 수 없는 앱 설치" 허용 화면이 먼저 나올 수 있습니다. '
        '허용한 뒤 돌아와서 "다시 시도"를 눌러 주세요.',
        style: TextStyle(height: 1.5, color: AppColors.muted),
      );
    } else {
      title = 'v${widget.rel.version} 내려받는 중…';
      body = Column(mainAxisSize: MainAxisSize.min, children: [
        LinearProgressIndicator(value: _progress, minHeight: 8, borderRadius: BorderRadius.circular(4)),
        const SizedBox(height: 12),
        Text(_progress == null ? '준비 중' : '${(_progress! * 100).round()}%'),
      ]);
    }
    final done = _error != null || _installing;
    return AlertDialog(
      title: Text(title, style: const TextStyle(fontSize: 18)),
      content: body,
      actions: [
        if (done) TextButton(onPressed: () => Navigator.pop(context), child: const Text('닫기')),
        if (done) TextButton(onPressed: _openWeb, child: const Text('웹에서 받기')),
        if (done)
          FilledButton(
            onPressed: _needPermission || _error != null || _installing ? _start : null,
            child: const Text('다시 시도'),
          ),
      ],
    );
  }
}
