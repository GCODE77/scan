// 키를 하나씩 빠뜨리거나 바꾼 '틀린 직렬화'가 왕복 검사에서 실패로 잡히는지.
// 기준 문서는 모든 필드가 기본값이 아닌 견본('전부 섞음')이라, 어느 키가 빠져도 값이 달라진다.
import 'dart:convert';

import 'package:store_test/store_codec.dart';
import 'package:test/test.dart';

import 'describe.dart';
import 'samples.dart';

final files = {'mask_p12a.png', 'mask_p12c.png'};

/// 왕복 검사: 직렬화 결과를 불러와 원래 문서와 모든 필드가 같은지. 같으면 true.
bool roundtripOk(DocData original, Object? Function(DocData) serialize) {
  try {
    final text = jsonEncode(serialize(original));
    final back = docFromJson(jsonDecode(text) as Map<String, dynamic>, files: files);
    return descDoc(back) == descDoc(original) && keepFiles(back).toString() == keepFiles(original).toString();
  } catch (_) {
    return false; // 불러오다 터져도 '잡힌 것'
  }
}

typedef Mut = void Function(J doc);

J deepCopy(Object o) => jsonDecode(jsonEncode(o)) as J;

/// 진짜 직렬화 결과를 복사해서 [mut] 로 망가뜨린 직렬화.
Object? Function(DocData) mutant(Mut mut) => (d) {
      final j = deepCopy(docToJson(d));
      mut(j);
      return j;
    };

J pg(J d, [int i = 0]) => (d['pages'] as List)[i] as J;
J sh(J d, String k) => pg(d)[k] as J;

void main() {
  final sample = allSamples().firstWhere((s) => s.label == '전부 섞음');
  final original = docFromJson(deepCopy(sample.json), files: files);

  test('대조: 진짜 직렬화는 통과', () {
    expect(roundtripOk(original, docToJson), true);
  });

  test('대조: 기준 문서는 모든 키가 기본값이 아니다', () {
    final j = docToJson(original);
    for (final k in ['tags', 'memo', 'folder', 'ocrLang', 'locked']) {
      expect(j[k], isNotNull, reason: k);
    }
    final p = pg(j);
    expect(p['strength'], isNot(1.0));
    expect(p['cleaned'], true);
    expect((p['stamps'] as List), isNotEmpty);
    expect(p['ocr'], isNotNull);
    expect((p['annotations'] as List).length, 4);
    expect(p['memo'], isNotEmpty);
    expect((p['shape'] as J).containsKey('leftBow'), true);
    expect((p['shape'] as J).containsKey('rightBow'), true);
    expect(original.pages.first.hasMask, true);
  });

  var count = 0;
  void caught(String label, Mut m) {
    count++;
    test('실패로 잡힘: $label', () => expect(roundtripOk(original, mutant(m)), false));
  }

  // 문서 키
  for (final k in ['id', 'name', 'created', 'updated', 'folder', 'tags', 'memo', 'ocrLang', 'locked', 'pages']) {
    caught('문서 키 빠짐 $k', (j) => j.remove(k));
  }
  caught('문서 id 바뀜', (j) => j['id'] = 'zzz');
  caught('문서 name 바뀜', (j) => j['name'] = 'other');
  caught('문서 updated 바뀜', (j) => j['updated'] = '2030-01-01T00:00:00.000');
  caught('문서 folder 바뀜', (j) => j['folder'] = null);
  caught('문서 tags 순서 바뀜', (j) => j['tags'] = (j['tags'] as List).reversed.toList());
  caught('문서 memo 바뀜', (j) => j['memo'] = '');
  caught('문서 ocrLang 바뀜', (j) => j['ocrLang'] = 'ko');
  caught('문서 ocrLang 모르는 값', (j) => j['ocrLang'] = 'xx');
  caught('문서 locked 바뀜', (j) => j['locked'] = false);
  caught('문서 locked 가 글자로 바뀜', (j) => j['locked'] = 'true');
  caught('페이지 한 장 빠짐', (j) => (j['pages'] as List).removeLast());

  // 페이지 키
  for (final k in [
    'id', 'src', 'w', 'h', 'detShape', 'shape', 'part', 'mode', 'turns', 'strength', 'cleaned', 'stamps', 'ocr', 'annotations',
    'memo'
  ]) {
    caught('페이지 키 빠짐 $k', (j) => pg(j).remove(k));
  }
  caught('페이지 id 바뀜', (j) => pg(j)['id'] = 'q');
  caught('페이지 src 바뀜', (j) => pg(j)['src'] = 'q');
  caught('페이지 w 바뀜', (j) => pg(j)['w'] = 1);
  caught('페이지 h 바뀜', (j) => pg(j)['h'] = 1);
  caught('페이지 part 바뀜', (j) => pg(j)['part'] = 9);
  caught('페이지 mode 바뀜', (j) => pg(j)['mode'] = 'color');
  caught('페이지 turns 바뀜', (j) => pg(j)['turns'] = 0);
  caught('페이지 strength 바뀜', (j) => pg(j)['strength'] = 1.0);
  caught('페이지 cleaned 바뀜', (j) => pg(j)['cleaned'] = false);
  caught('페이지 memo 바뀜', (j) => pg(j)['memo'] = 'x');
  caught('페이지 ocr null 로 바뀜', (j) => pg(j)['ocr'] = null);

  // 윤곽 키 (detShape, shape 각각)
  for (final sk in ['detShape', 'shape']) {
    for (final k in ['top', 'bottom', 'spread', 'leftBow', 'rightBow']) {
      caught('$sk 키 빠짐 $k', (j) => sh(j, sk).remove(k));
    }
    caught('$sk top 좌표 바뀜', (j) => (sh(j, sk)['top'] as List)[0][0] = 99.0);
    caught('$sk bottom 좌표 바뀜', (j) => (sh(j, sk)['bottom'] as List)[1][1] = 99.0);
    caught('$sk spread 바뀜', (j) => sh(j, sk)['spread'] = !(sh(j, sk)['spread'] as bool));
    caught('$sk leftBow 바뀜', (j) => sh(j, sk)['leftBow'] = [0.0, 0.0]);
    caught('$sk rightBow 값 바뀜', (j) => sh(j, sk)['rightBow'] = [9.0, 9.0]);
  }

  // 서명 키
  for (final k in ['l', 't', 'w', 'h', 'r']) {
    caught('서명 키 빠짐 $k', (j) => ((pg(j)['stamps'] as List)[0] as J).remove(k));
  }
  caught('서명 개수 줄음', (j) => pg(j)['stamps'] = []);
  caught('서명 r 바뀜', (j) => ((pg(j)['stamps'] as List)[0] as J)['r'] = 0);

  // 주석 키 (선: k c w p, 글자 상자: k l t w h r)
  J an(J j, int i) => (pg(j)['annotations'] as List)[i] as J;
  for (final k in ['k', 'c', 'w', 'p']) {
    caught('주석(선) 키 빠짐 $k', (j) => an(j, 0).remove(k));
    caught('주석(형광펜) 키 빠짐 $k', (j) => an(j, 2).remove(k));
  }
  for (final k in ['k', 'l', 't', 'w', 'h', 'r']) {
    caught('주석(글자) 키 빠짐 $k', (j) => an(j, 1).remove(k));
  }
  caught('주석 전부 빠짐', (j) => pg(j)['annotations'] = []);
  caught('주석 하나 빠짐', (j) => (pg(j)['annotations'] as List).removeLast());
  caught('주석 순서 바뀜', (j) {
    final l = pg(j)['annotations'] as List;
    final r = l.reversed.toList();
    l
      ..clear()
      ..addAll(r);
  });
  caught('주석 종류 바뀜 pen→hl', (j) => an(j, 0)['k'] = 'hl');
  caught('주석 색 바뀜', (j) => an(j, 0)['c'] = 0xFF000000);
  caught('주석 굵기 바뀜', (j) => an(j, 0)['w'] = 0.01);
  caught('주석 점 하나 빠짐', (j) => (an(j, 0)['p'] as List).removeLast());
  caught('주석 점 좌표 바뀜', (j) => (an(j, 2)['p'] as List)[1][0] = 0.9);
  caught('주석 글자 상자 위치 바뀜', (j) => an(j, 1)['l'] = 0.0);
  caught('주석 글자 상자 회전 바뀜', (j) => an(j, 3)['r'] = 0);

  // 글자 인식 키
  for (final k in ['t', 'b']) {
    caught('OCR 키 빠짐 $k', (j) => ((pg(j)['ocr'] as List)[0] as J).remove(k));
  }
  caught('OCR 줄 빠짐', (j) => (pg(j)['ocr'] as List).removeLast());
  caught('OCR 글자 바뀜', (j) => ((pg(j)['ocr'] as List)[1] as J)['t'] = 'x');
  caught('OCR 박스 바뀜', (j) => ((pg(j)['ocr'] as List)[0] as J)['b'] = [0.0, 0.0, 0.0, 0.0]);

  test('변종 수 기록', () => print('변종 $count 개 모두 실패로 잡힘'));
}
