import 'package:flutter/material.dart';

import 'card_parse.dart';
import 'card_screen.dart';
import 'ocr.dart';

/// 페이지들을 명함으로 연락처에 저장하는 공통 흐름 (보관함 메뉴, 편집 화면, 저장 시트, 명함 촬영).
/// 여러 장이면 이 페이지만/차례로 모두를 묻고, 글자 인식이 안 된 페이지는 먼저 읽는다.
/// 돌려주는 값: 연락처에 한 장이라도 저장했으면 saved, 글자 인식을 새로 했으면 ocrChanged.
Future<({bool saved, bool ocrChanged})> cardFromPages(
  BuildContext context,
  List<ScanPage> pages, {
  int current = 0,
  OcrLang lang = OcrLang.korean,
  bool askAll = true,
}) async {
  var saved = false, ocrChanged = false;
  if (pages.isEmpty) return (saved: false, ocrChanged: false);
  final cur = pages[current.clamp(0, pages.length - 1)];
  var targets = [cur];
  if (askAll && pages.length > 1) {
    final all = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('명함을 연락처로'),
        content: Text('${pages.indexOf(cur) + 1}번 페이지만 할까요, 모든 페이지(${pages.length}장)를 차례로 할까요?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('취소')),
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('이 페이지만')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('차례로 모두')),
        ],
      ),
    );
    if (all == null) return (saved: false, ocrChanged: false);
    if (all) targets = List.of(pages);
  }
  for (var n = 0; n < targets.length; n++) {
    final p = targets[n];
    if (!context.mounted) break;
    if (!pages.contains(p)) continue; // 작업 중에 지워진 페이지
    if (p.ocr == null) {
      final nav = Navigator.of(context);
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => const PopScope(
          canPop: false,
          child: AlertDialog(
            content: Row(children: [
              SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.5)),
              SizedBox(width: 16),
              Expanded(child: Text('명함 글자를 읽는 중…')),
            ]),
          ),
        ),
      );
      Object? err;
      try {
        p.ocr = await Ocr.recognize(p, lang: lang);
        ocrChanged = true;
      } catch (e) {
        err = e;
      } finally {
        nav.pop();
      }
      if (err != null) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text(err is OcrLangMissing
                  ? '${err.lang.label} 언어를 아직 받지 않았습니다. 보관함 메뉴의 OCR 언어 추가에서 받아 주세요'
                  : '글자를 읽지 못했습니다. 다시 시도해 주세요')));
        }
        break;
      }
    }
    if (!context.mounted) break;
    final lines = [
      for (final l in p.ocr!.lines) CardLine(l.text, l.box.left, l.box.top, l.box.right, l.box.bottom),
    ];
    if (lines.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(targets.length > 1
              ? '${n + 1}번째 페이지에서 글자를 찾지 못했습니다. 직접 입력해 주세요'
              : '글자를 찾지 못했습니다. 칸에 직접 입력해 주세요')));
      // 글자를 못 읽어도 빈 칸으로 열어 사용자가 직접 입력할 수 있게 한다
    }
    final r = await Navigator.push<CardResult>(
      context,
      MaterialPageRoute(builder: (_) => CardScreen(jpg: p.jpg, lines: lines, position: n + 1, total: targets.length)),
    );
    if (r == CardResult.saved) saved = true;
    if (r == null || r == CardResult.cancelled) break;
  }
  return (saved: saved, ocrChanged: ocrChanged);
}
