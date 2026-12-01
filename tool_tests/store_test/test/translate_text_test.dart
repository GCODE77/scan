import 'package:store_test/translate_text.dart';
import 'package:test/test.dart';

TLine l(String t, double top, {double left = 0, double right = 400}) =>
    TLine(t, top: top, bottom: top + 10, left: left, right: right);

void main() {
  test('같은 문단의 줄은 하나로 이어진다', () {
    final r = groupLines([l('The quick brown fox', 0), l('jumps over the', 12), l('lazy dog.', 24)]);
    expect(r, ['The quick brown fox jumps over the lazy dog.']);
  });

  test('줄 사이 간격이 크면 문단을 나눈다', () {
    final r = groupLines([l('First para line.', 0), l('Second para.', 30)]);
    expect(r, ['First para line.', 'Second para.']);
  });

  test('문장이 끝나고 줄이 짧으면 다음 줄은 새 문단', () {
    final r = groupLines([l('A long first line of text', 0), l('ends here.', 12, right: 150), l('Next one starts.', 24)]);
    expect(r, ['A long first line of text ends here.', 'Next one starts.']);
  });

  test('들여쓴 줄은 새 문단', () {
    final r = groupLines([l('Para one ends.', 0, right: 300), l('Para two begins', 12, left: 40), l('and goes on.', 24)]);
    expect(r.length, 2);
    expect(r[1], 'Para two begins and goes on.');
  });

  test('줄 끝 하이픈은 붙여 단어를 잇는다', () {
    expect(groupLines([l('inter-', 0), l('national law', 12)]), ['international law']);
  });

  test('일본어는 줄을 띄우지 않고 잇는다', () {
    expect(groupLines([l('今日は天気が', 0), l('よいです。', 12)]), ['今日は天気がよいです。']);
  });

  test('한글은 띄어서 잇는다', () {
    expect(groupLines([l('안녕하세요 저는', 0), l('북스캔입니다', 12)]), ['안녕하세요 저는 북스캔입니다']);
  });

  test('빈 줄과 빈 입력', () {
    expect(groupLines([]), isEmpty);
    expect(groupLines([const TLine('  '), const TLine('')]), isEmpty);
  });

  test('위치 없는 글자는 빈 줄로 문단을 나눈다', () {
    expect(groupText('Line one\nline two.\n\nNew para here\ncontinues'), ['Line one line two.', 'New para here continues']);
  });

  test('위치 없을 때 목록 표시는 새 문단', () {
    expect(groupText('Intro\n- item one\n- item two'), ['Intro', '- item one', '- item two']);
  });

  test('긴 문단은 문장 끝에서 자른다', () {
    final s = List.filled(30, 'This is a sentence.').join(' ');
    final parts = splitForTranslate(s, maxChars: 100);
    expect(parts.every((p) => p.length <= 100), isTrue);
    expect(parts.every((p) => p.endsWith('.')), isTrue);
    expect(parts.join(' '), s);
  });

  test('문장 하나가 너무 길면 공백, 그래도 길면 글자 수로 자른다', () {
    final parts = splitForTranslate(List.filled(50, 'word').join(' '), maxChars: 60);
    expect(parts.every((p) => p.length <= 60), isTrue);
    final long = splitForTranslate('가' * 250, maxChars: 100);
    expect(long.map((p) => p.length).toList(), [100, 100, 50]);
  });

  test('짧은 문단은 그대로, 빈 문단은 없음', () {
    expect(splitForTranslate('Hi.'), ['Hi.']);
    expect(splitForTranslate('   '), isEmpty);
  });

  test('환경 설정 json 왕복과 고장난 입력', () {
    const p = TranslatePrefs(source: 'en', target: 'ja');
    final r = TranslatePrefs.fromJson(p.toJson());
    expect((r.source, r.target), ('en', 'ja'));
    expect(TranslatePrefs.fromJson('깨진').target, 'ko');
    expect(TranslatePrefs.fromJson(null).source, isNull);
    expect(TranslatePrefs.fromJson('{"target":5}').target, 'ko');
  });

  test('TXT 만들기: 번역만, 원문과 번역 같이', () {
    expect(buildTranslationTxt(['a', 'b'], ['가', '나']), '가\n\n나');
    expect(buildTranslationTxt(['a', 'b'], ['가', '나'], both: true), 'a\n\n가\n\nb\n\n나');
  });
}
