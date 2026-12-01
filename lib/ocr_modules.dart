import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'ocr.dart';

/// 추가 OCR 언어 모델을 Google Play 서비스에서 받아 오는 창구 (android: OcrModules.kt).
/// 한국어(기본)는 앱에 묶여 있어 늘 설치된 것으로 본다. 모델은 우리 서버가 아니라 Google Play 서비스가 내려준다.
class OcrModules {
  static const _ch = MethodChannel('bookscan/ocr_modules');
  static final _progress = <String, ValueNotifier<double?>>{};
  static var _wired = false;

  static void _wire() {
    if (_wired) return;
    _wired = true;
    _ch.setMethodCallHandler((call) async {
      if (call.method != 'progress') return;
      final m = Map<String, dynamic>.from(call.arguments as Map);
      final total = (m['total'] as num).toDouble();
      final done = (m['done'] as num).toDouble();
      // 크기를 아직 모르면 null (진행 막대를 빙글빙글로)
      _notifier(m['lang'] as String).value = total > 0 ? (done / total).clamp(0.0, 1.0) : null;
    });
  }

  static ValueNotifier<double?> _notifier(String code) => _progress.putIfAbsent(code, () => ValueNotifier(null));

  /// 받는 중 진행률 0~1 (모르면 null)
  static ValueNotifier<double?> progressOf(OcrLang l) => _notifier(l.code);

  static Future<bool> isInstalled(OcrLang l) async {
    if (l == OcrLang.korean) return true;
    _wire();
    try {
      return await _ch.invokeMethod<bool>('status', {'lang': l.code}) ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 받기. 성공하면 true.
  static Future<bool> install(OcrLang l) async {
    if (l == OcrLang.korean) return true;
    _wire();
    _notifier(l.code).value = null;
    try {
      final r = await _ch.invokeMethod<Map>('install', {'lang': l.code});
      return r?['status'] == 'ok';
    } catch (_) {
      return false;
    }
  }

  /// 더는 쓰지 않는다고 알린다 (공간이 모자랄 때 Play 서비스가 정리). 바로 지워진다는 보장은 없다.
  static Future<bool> release(OcrLang l) async {
    if (l == OcrLang.korean) return false;
    _wire();
    try {
      return await _ch.invokeMethod<bool>('release', {'lang': l.code}) ?? false;
    } catch (_) {
      return false;
    }
  }
}

/// 이 언어를 쓸 수 있게 한다. 아직 안 받았으면 받을지 묻고 받는다. 쓸 수 있으면 true.
Future<bool> ensureOcrLang(BuildContext context, OcrLang lang) async {
  if (await OcrModules.isInstalled(lang)) return true;
  if (!context.mounted) return false;
  final go = await showDialog<bool>(
    context: context,
    builder: (d) => AlertDialog(
      title: Text('${lang.label} 받기'),
      content: const Text('이 언어는 아직 받지 않았습니다. 지금 받을까요?\n수 MB이고 인터넷이 필요합니다. Wi-Fi에서 받기를 권합니다.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('취소')),
        FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('받기')),
      ],
    ),
  );
  if (go != true || !context.mounted) return false;
  final prog = OcrModules.progressOf(lang);
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (d) => PopScope(
      canPop: false,
      child: AlertDialog(
        title: Text('${lang.label} 받는 중'),
        content: ValueListenableBuilder<double?>(
          valueListenable: prog,
          builder: (_, v, _) => Column(mainAxisSize: MainAxisSize.min, children: [
            LinearProgressIndicator(value: v),
            const SizedBox(height: 12),
            Text(v == null ? '준비 중…' : '${(v * 100).round()}%'),
          ]),
        ),
      ),
    ),
  );
  final ok = await OcrModules.install(lang);
  if (context.mounted) {
    Navigator.of(context, rootNavigator: true).pop();
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('언어를 받지 못했습니다. 인터넷 연결과 Google Play 서비스를 확인한 뒤 다시 해 주세요')));
    }
  }
  return ok;
}
