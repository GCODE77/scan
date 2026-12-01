import 'package:flutter/material.dart';

import 'theme.dart';
import 'translate_service.dart';

/// '번역 언어' 화면: 받아 둔 번역 모델을 보고 지운다.
class TranslateModelsScreen extends StatefulWidget {
  const TranslateModelsScreen({super.key});

  @override
  State<TranslateModelsScreen> createState() => _TranslateModelsScreenState();
}

class _TranslateModelsScreenState extends State<TranslateModelsScreen> {
  List<TLang>? _have;
  final _busy = <String>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final r = await Future.wait([for (final l in kTranslateLangs) TranslateService.isDownloaded(l)]);
    if (!mounted) return;
    setState(() => _have = [for (var i = 0; i < kTranslateLangs.length; i++) if (r[i]) kTranslateLangs[i]]);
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
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final have = _have;
    return Scaffold(
      appBar: AppBar(title: const Text('번역 언어')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
        children: [
          const Text(
              '번역 모델은 편집 화면의 텍스트 추출에서 번역을 처음 쓸 때 받습니다. 언어마다 약 30MB이고, Wi-Fi가 아니면 모바일 데이터가 쓰입니다. '
              '받은 뒤에는 인터넷 없이 번역합니다. 모델은 Google이 제공하며 비용은 없습니다. 영어가 끼지 않은 번역은 영어 모델도 함께 씁니다.',
              style: TextStyle(color: AppColors.muted)),
          const SizedBox(height: 16),
          if (have == null)
            const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()))
          else if (have.isEmpty)
            const Text('받은 번역 모델이 없습니다')
          else
            for (final l in have)
              Card(
                child: ListTile(
                  title: Text(l.label, style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: const Text('약 30MB'),
                  trailing: _busy.contains(l.code)
                      ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                      : TextButton(onPressed: () => _delete(l), child: const Text('지우기')),
                ),
              ),
        ],
      ),
    );
  }
}
