import 'dart:convert';
import 'package:store_test/store_codec.dart';
import 'package:test/test.dart';

// 모자이크(원본 교체) 뒤 저장 때 옛 원본(src_)이 남지 않는지: 앱은 모자이크한 페이지(와 같은 원본을 쓰던 양면 짝)의
// 원본을 자기 편 이미지(새 원본 번호 = 페이지 번호)로 바꾼다. 그 결과를 keepFiles 로 확인한다.
ShapeData sh() => ShapeData([(0, 0), (10, 0)], [(0, 10), (10, 10)], false);

PageData page(String id, String src, {int part = 0}) => PageData(
    id: id, src: src, w: 10, h: 10, detShape: sh(), shape: sh(), part: part, mode: 'original', turns: 0);

DocData doc(List<PageData> pages) =>
    DocData(id: 'd', name: 'n', created: DateTime(2026), updated: DateTime(2026), pages: pages);

void main() {
  test('양면 사진: 한 장만 모자이크해도 짝과 함께 옛 원본이 목록에서 빠진다', () {
    final before = doc([page('a', 'S', part: 0), page('b', 'S', part: 1), page('c', 'T')]);
    expect(keepFiles(before), contains(srcFileName('S')));
    // 앱의 교체: a 와 짝 b 는 각자 자기 번호가 원본, c 는 그대로
    final after = doc([page('a', 'a'), page('b', 'b'), page('c', 'T')]);
    final keep = keepFiles(after);
    expect(keep, isNot(contains(srcFileName('S'))));
    expect(keep, containsAll([srcFileName('a'), srcFileName('b'), srcFileName('T')]));
  });

  test('짝만 남기고 옛 원본을 쓰는 페이지가 하나라도 있으면 그 원본은 남는다(교체 누락 검출)', () {
    final missed = doc([page('a', 'a'), page('b', 'S', part: 1)]);
    expect(keepFiles(missed), contains(srcFileName('S')));
  });

  test('교체한 문서도 저장 왕복에서 원본 번호가 그대로', () {
    final after = doc([page('a', 'a'), page('b', 'b')]);
    final back = docFromJson(
        (jsonDecode(docToJsonString(after))), files: const {});
    expect([for (final p in back.pages) p.src], ['a', 'b']);
    expect([for (final p in back.pages) p.part], [0, 0]);
    expect(keepFiles(back), keepFiles(after));
  });
}
