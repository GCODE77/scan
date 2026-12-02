import 'package:flutter/material.dart';

import 'theme.dart';
import 'translate_service.dart';
import 'translate_text.dart';

/// '번역 언어' 화면: 지원하는 모든 언어와 받음 여부를 보여 주고, 바로 받거나 지운다.
class TranslateModelsScreen extends StatefulWidget {
  const TranslateModelsScreen({super.key});

  @override
  State<TranslateModelsScreen> createState() => _TranslateModelsScreenState();
}

class _TranslateModelsScreenState extends State<TranslateModelsScreen> {
  /// null 이면 아직 확인 전
  Map<String, bool>? _have;
  final _busy = <String>{};
  final _failed = <String, TransFail>{};
  var _noticed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final r = await Future.wait([for (final l in kTranslateLangs) TranslateService.isDownloaded(l)]);
    if (!mounted) return;
    setState(() => _have = {for (var i = 0; i < kTranslateLangs.length; i++) kTranslateLangs[i].code: r[i]});
  }

  Future<bool> _confirmDownload(TLang l) async {
    if (_noticed) return true;
    final go = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('${l.label} 번역 모델 받기'),
        content: const Text('약 30MB입니다. Wi-Fi가 아니어도 모바일 데이터로 받을 수 있으니, 데이터 요금이 걱정되면 Wi-Fi에서 받으세요.\n'
            '한 번 받으면 인터넷 없이 번역합니다. 이 안내는 이 화면에서 한 번만 보입니다.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('취소')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('받기')),
        ],
      ),
    );
    if (go == true) _noticed = true;
    return go == true && mounted;
  }

  Future<void> _download(TLang l) async {
    if (_busy.contains(l.code)) return;
    if (!await _confirmDownload(l)) return;
    setState(() {
      _busy.add(l.code);
      _failed.remove(l.code);
    });
    final fail = await TranslateService.downloadEx(l);
    if (!mounted) return;
    setState(() {
      _busy.remove(l.code);
      if (fail == null) {
        _have?[l.code] = true;
      } else {
        _failed[l.code] = fail;
      }
    });
  }

  Future<void> _delete(TLang l) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('${l.label} 번역 모델 지우기'),
        content: const Text('약 30MB의 공간을 비웁니다. 이 언어로 다시 번역하려면 모델을 다시 받아야 합니다.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('취소')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('지우기')),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _busy.add(l.code));
    final done = await TranslateService.delete(l);
    if (!mounted) return;
    setState(() => _busy.remove(l.code));
    if (!done) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('지우지 못했습니다. 잠시 뒤 다시 시도해 주세요')));
    }
    final now = await TranslateService.isDownloaded(l);
    if (!mounted) return;
    setState(() => _have?[l.code] = now);
  }

  Widget _row(TLang l) {
    final have = _have![l.code] ?? false;
    final busy = _busy.contains(l.code);
    final fail = _failed[l.code];
    final String status;
    Color? color;
    if (busy && !have) {
      status = '받는 중...';
    } else if (busy) {
      status = '지우는 중...';
    } else if (fail != null) {
      status = transFailMessage(fail);
      color = Theme.of(context).colorScheme.error;
    } else if (have) {
      status = '받음 ✓';
      color = Colors.green.shade700;
    } else {
      status = '안 받음';
    }
    return Card(
      child: ListTile(
        title: Text(l.label, style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text(status, style: TextStyle(color: color ?? AppColors.muted, fontWeight: have ? FontWeight.w600 : null)),
        trailing: busy
            ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
            : have
                ? TextButton(onPressed: () => _delete(l), child: const Text('지우기'))
                : FilledButton.tonal(
                    onPressed: () => _download(l),
                    child: Text(fail != null ? '다시 시도' : '받기'),
                  ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final have = _have;
    final count = have?.values.where((v) => v).length ?? 0;
    return Scaffold(
      appBar: AppBar(
        title: const Text('번역 언어'),
        actions: [IconButton(tooltip: '다시 확인', icon: const Icon(Icons.refresh_rounded), onPressed: _load)],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
        children: [
          if (have != null)
            Text(modelSummary(count, kTranslateLangs.length),
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          const Text(
              '언어마다 약 30MB입니다. 모바일 데이터로도 받을 수 있고, 받은 뒤에는 인터넷 없이 번역합니다. '
              '모델은 Google이 제공하며 비용은 없습니다. 영어가 끼지 않은 번역은 영어 모델도 함께 씁니다. '
              '용량은 대략이며 실제와 다를 수 있습니다.',
              style: TextStyle(color: AppColors.muted)),
          const SizedBox(height: 12),
          if (have == null)
            const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()))
          else
            for (final l in kTranslateLangs) _row(l),
        ],
      ),
    );
  }
}
