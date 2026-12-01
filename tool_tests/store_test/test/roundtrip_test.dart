import 'dart:convert';

import 'package:store_test/store_codec.dart';
import 'package:test/test.dart';

import 'describe.dart';
import 'samples.dart';

Set<String> filesOf(Sample s) => {for (final id in s.maskIds) 'mask_$id.png'};

DocData load(String text, Set<String> files) =>
    docFromJson(jsonDecode(text) as Map<String, dynamic>, files: files);

void main() {
  final samples = allSamples();

  test('견본 수와 이름 중복 없음', () {
    expect(samples.length, greaterThanOrEqualTo(15));
    expect({for (final s in samples) s.label}.length, samples.length);
    expect({for (final s in samples) s.json['id']}.length, samples.length);
  });

  group('불러오기 → 저장 → 다시 불러오기', () {
    for (final s in samples) {
      test(s.label, () {
        final files = filesOf(s);
        final a = load(s.text, files);
        final saved1 = docToJsonString(a);
        final b = load(saved1, files);
        final saved2 = docToJsonString(b);
        // 모든 필드가 같다
        expect(descDoc(b), descDoc(a));
        // 한 번 저장한 뒤에는 글자까지 같다
        expect(saved2, saved1);
        // 새 형식 견본은 원본 글자와 한 글자도 다르지 않다
        if (s.exactString) expect(saved1, s.text);
        // 남길 파일: 두 번 모두 기대 목록과 같다
        expect(keepFiles(a), s.expectedKeep());
        expect(keepFiles(b), s.expectedKeep());
        // 목록용 머리 정보도 본문과 맞다
        final h = docHeaderFromJson(jsonDecode(saved1) as Map<String, dynamic>);
        expect(h.pageCount, a.pages.length);
        expect(h.tags, a.tags);
        expect(h.memo, a.memo);
        expect(h.folder, a.folder);
        expect(h.locked, a.locked);
        expect(h.ocrTexts, [for (final p in a.pages) p.ocr?.map((l) => l.text).join(' ')]);
        expect(h.pageMemos, [for (final p in a.pages) p.memo]);
      });
    }
  });

  test('옛 문서는 빠진 키를 기본값으로 읽는다', () {
    final s = samples.firstWhere((s) => s.label.startsWith('옛 문서(bow'));
    final d = load(s.text, {});
    for (final p in d.pages) {
      expect(p.strength, 1.0);
      expect(p.cleaned, false);
      expect(p.stamps, isEmpty);
      expect(p.ocr, isNull);
      expect(p.memo, '');
      expect(p.detShape.leftBow, kZeroPt);
      expect(p.shape.rightBow, kZeroPt);
    }
    expect(d.tags, isEmpty);
    expect(d.memo, '');
    expect(d.ocrLang, 'ko');
    expect(d.locked, false);
    final out = jsonDecode(docToJsonString(d)) as Map<String, dynamic>;
    expect(out.containsKey('tags'), false);
    expect(out.containsKey('memo'), false);
    expect(out.containsKey('ocrLang'), false);
    expect(out.containsKey('locked'), false);
    expect((out['pages'] as List).first.containsKey('memo'), false);
  });

  test('mask 는 파일 목록이 주어질 때만 알아낸다', () {
    final s = samples.firstWhere((s) => s.label == 'mask');
    expect(load(s.text, {}).pages.first.hasMask, false);
    expect(load(s.text, {'mask_p03.png'}).pages.first.hasMask, true);
    expect(docFromJson(jsonDecode(s.text) as Map<String, dynamic>).pages.first.hasMask, false);
  });

  test('모르는 키는 버려진다 (새 필드는 코덱에 먼저 넣어야 한다는 규칙의 증거)', () {
    final j = Map<String, dynamic>.from(jsonDecode(samples.first.text) as Map);
    j['newField'] = 1;
    expect(jsonDecode(docToJsonString(docFromJson(j))).containsKey('newField'), false);
  });

  group('보조 함수', () {
    test('srcIdOfPath, 파일 이름', () {
      expect(srcIdOfPath('/data/docs/d1/src_abc123.jpg'), 'abc123');
      expect(srcFileName('a'), 'src_a.jpg');
      expect(flatFileName('a'), 'flat_a.jpg');
      expect(pageFileName('a'), 'page_a.jpg');
      expect(maskFileName('a'), 'mask_a.png');
      expect(stampFileName('a', 2), 'stamp_a_2.png');
    });

    test('withFolder / withTags', () {
      final d = load(samples.firstWhere((s) => s.label == '폴더 있음').text, {});
      expect(withFolder(d, null).folder, isNull);
      expect(withFolder(d, 'X').folder, 'X');
      expect(withFolder(d, 'X').updated, d.updated);
      expect(withTags(d, ['q']).tags, ['q']);
      expect(withTags(d, ['q']).updated, d.updated);
      expect(descPage(withTags(d, ['q']).pages.first), descPage(d.pages.first));
    });

    test('shrinkScale / scaledDoc', () {
      expect(shrinkScale(1000, 800, 1000), 1);
      expect(shrinkScale(1000, 800, 960), 1); // 0.96 >= 0.95
      expect(shrinkScale(4000, 3000, 2000), 0.5);
      expect(shrinkScale(3000, 4000, 2000), 0.5);
      final d = load(samples.firstWhere((s) => s.label == '전부 섞음').text, {'mask_p12a.png'});
      final r = scaledDoc(d, {'s12': 0.5});
      expect(r.pages[0].w, 600);
      expect(r.pages[0].h, 800);
      expect(r.pages[0].shape.leftBow, (1.75, -1.125));
      expect(r.pages[0].detShape.top.first, (0.5, 0.5));
      expect(r.pages[0].detShape.leftBow, (3.5, 4.0));
      expect(r.pages[1].w, 600);
      expect(identical(r.pages[2], d.pages[2]), true); // 배율 없는 원본은 그대로
      expect(r.pages[0].memo, d.pages[0].memo);
      expect(r.pages[0].hasMask, true);
      expect(keepFiles(r), keepFiles(d));
      // 배율 1 이면 같은 객체
      expect(identical(scaledDoc(d, {'s12': 1.0}).pages[0], d.pages[0]), true);
      // 줄인 뒤에도 저장 왕복이 같다
      final again = load(docToJsonString(r), {'mask_p12a.png'});
      expect(descDoc(again), descDoc(r));
    });
  });
}
