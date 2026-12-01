import 'package:flutter/material.dart';

import 'ocr.dart';
import 'ocr_modules.dart';
import 'theme.dart';

/// 'OCR 언어 추가' 화면: 중국어·일본어·데바나가리 모델을 필요할 때만 받는다.
class OcrLangScreen extends StatefulWidget {
  const OcrLangScreen({super.key});

  @override
  State<OcrLangScreen> createState() => _OcrLangScreenState();
}

class _OcrLangScreenState extends State<OcrLangScreen> {
  final _installed = <OcrLang, bool?>{};
  final _busy = <OcrLang>{};

  static final _extra = [for (final l in OcrLang.values) if (l != OcrLang.korean) l];

  @override
  void initState() {
    super.initState();
    for (final l in _extra) {
      _check(l);
    }
  }

  Future<void> _check(OcrLang l) async {
    final ok = await OcrModules.isInstalled(l);
    if (mounted) setState(() => _installed[l] = ok);
  }

  Future<void> _get(OcrLang l) async {
    setState(() => _busy.add(l));
    final ok = await OcrModules.install(l);
    if (!mounted) return;
    setState(() => _busy.remove(l));
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('언어를 받지 못했습니다. 인터넷 연결과 Google Play 서비스를 확인한 뒤 다시 해 주세요')));
    }
    _check(l);
  }

  Future<void> _release(OcrLang l) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('${l.label} 정리'),
        content: const Text('이 언어를 더 쓰지 않는다고 알립니다. 휴대폰 공간이 모자랄 때 Google Play 서비스가 지울 수 있고, 바로 지워지지는 않을 수 있습니다.\n이 언어로 설정한 문서는 다시 받기 전까지 글자를 읽지 못합니다.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('취소')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('정리')),
        ],
      ),
    );
    if (ok != true) return;
    await OcrModules.release(l);
    _check(l);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('OCR 언어 추가')),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
          children: [
            const Text(
                '한국어·영어는 앱에 들어 있어 따로 받을 필요가 없습니다. 아래 언어는 필요한 것만 받으세요. '
                '언어마다 수 MB이고, 처음 받을 때는 인터넷이 필요합니다. Wi-Fi에서 받기를 권합니다. '
                '받은 뒤에는 인터넷 없이 읽습니다. 모델은 Google Play 서비스가 내려주며 비용은 없습니다.',
                style: TextStyle(color: AppColors.muted)),
            const SizedBox(height: 16),
            for (final l in _extra) _row(l),
          ],
        ),
      );

  Widget _row(OcrLang l) {
    final busy = _busy.contains(l);
    final inst = _installed[l];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(l.label, style: const TextStyle(fontWeight: FontWeight.w700))),
            if (inst == null && !busy)
              const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
            else if (busy)
              const Text('받는 중')
            else if (inst == true) ...[
              const Icon(Icons.check_circle_rounded, color: Colors.green, size: 20),
              const SizedBox(width: 4),
              const Text('설치됨'),
              TextButton(onPressed: () => _release(l), child: const Text('정리')),
            ] else
              FilledButton(onPressed: () => _get(l), child: const Text('받기')),
          ]),
          if (busy)
            ValueListenableBuilder<double?>(
              valueListenable: OcrModules.progressOf(l),
              builder: (_, v, _) => Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(children: [
                  Expanded(child: LinearProgressIndicator(value: v)),
                  const SizedBox(width: 8),
                  Text(v == null ? '준비 중' : '${(v * 100).round()}%'),
                ]),
              ),
            ),
        ]),
      ),
    );
  }
}
