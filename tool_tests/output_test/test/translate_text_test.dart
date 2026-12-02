import 'package:output_test/translate_text.dart';
import 'package:test/test.dart';

void main() {
  test('자주 쓰는 언어가 정해진 순서로 앞에 온다', () {
    final s = sortLangNames(kLangLabels.keys);
    expect(s.take(11).toList(), kCommonLangNames);
    expect(s.length, kLangLabels.length);
  });

  test('나머지는 한국어 이름 가나다순', () {
    final s = sortLangNames(kLangLabels.keys).skip(11).map(langLabel).toList();
    final sorted = [...s]..sort();
    expect(s, sorted);
    expect(s.first, '갈리시아어');
  });

  test('없는 언어는 건너뛰고 중복은 합친다', () {
    expect(sortLangNames(['thai', 'korean', 'thai', 'welsh', 'arabic']), ['korean', 'thai', 'arabic', 'welsh']);
  });

  test('이름 표는 59개, 이름 중복 없음, 한글만', () {
    expect(kLangLabels.length, 59);
    expect(kLangLabels.values.toSet().length, 59);
    for (final v in kLangLabels.values) {
      expect(RegExp(r'^[가-힣]+$').hasMatch(v), isTrue, reason: v);
    }
    for (final c in kCommonLangNames) {
      expect(kLangLabels.containsKey(c), isTrue);
    }
  });

  test('오류 분류', () {
    expect(classifyTransError(Exception('UnknownHostException: no address')), TransFail.network);
    expect(classifyTransError('Download timed out'), TransFail.network);
    expect(classifyTransError('ENOSPC: no space left'), TransFail.storage);
    expect(classifyTransError('something else'), TransFail.other);
  });

  test('오류 안내에 코드가 없다', () {
    for (final f in TransFail.values) {
      expect(transFailMessage(f), isNot(contains('Exception')));
      expect(transFailMessage(f).isNotEmpty, isTrue);
    }
  });

  test('받은 언어 요약', () {
    expect(modelSummary(0, 59), contains('없음'));
    expect(modelSummary(3, 59), contains('3개'));
    expect(modelSummary(3, 59), contains('90MB'));
  });
}
