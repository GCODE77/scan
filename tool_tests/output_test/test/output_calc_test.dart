import 'dart:math' as math;

import 'package:output_test/output_calc.dart';
import 'package:test/test.dart';

void main() {
  fileNameTests();
  group('워터마크 위치·크기', () {
    test('글자 크기는 페이지 너비의 12%이고 가운데에 놓인다', () {
      final s = watermarkStamp(pageW: 3000, pageH: 2000, pngW: 1000, pngH: 700, refFont: 240)!;
      final scale = 0.12 * 3000 / 240; // 1.5
      expect(s.width, closeTo(1000 * scale / 3000, 1e-9));
      expect(s.height, closeTo(700 * scale / 2000, 1e-9));
      expect(s.left + s.width / 2, closeTo(0.5, 1e-9));
      expect(s.top + s.height / 2, closeTo(0.5, 1e-9));
      expect(s.left, greaterThanOrEqualTo(0));
      expect(s.top, greaterThanOrEqualTo(0));
    });

    test('페이지 너비가 2배면 글자 픽셀 크기도 2배', () {
      final a = watermarkStamp(pageW: 1500, pageH: 1000, pngW: 800, pngH: 500, refFont: 240)!;
      final b = watermarkStamp(pageW: 3000, pageH: 2000, pngW: 800, pngH: 500, refFont: 240)!;
      expect(b.width * 3000, closeTo(2 * a.width * 1500, 1e-6));
    });

    test('긴 글자는 페이지의 96% 안으로 줄고 비율은 유지', () {
      final s = watermarkStamp(pageW: 1000, pageH: 1000, pngW: 3000, pngH: 1500, refFont: 240)!;
      expect(s.width, closeTo(0.96, 1e-9));
      expect(s.height, closeTo(0.48, 1e-9));
      expect(s.left, closeTo(0.02, 1e-9));
    });

    test('높이가 넘치면 높이 기준으로 줄인다 (정사각 그림 유지)', () {
      final s = watermarkStamp(pageW: 1000, pageH: 400, pngW: 600, pngH: 600, refFont: 240)!;
      expect(s.height, lessThanOrEqualTo(0.96 + 1e-9));
      expect(s.width * 1000, closeTo(s.height * 400, 1e-6));
    });

    test('잘못된 입력은 null', () {
      expect(watermarkStamp(pageW: 0, pageH: 10, pngW: 1, pngH: 1, refFont: 240), isNull);
      expect(watermarkStamp(pageW: 10, pageH: 10, pngW: 0, pngH: 1, refFont: 240), isNull);
      expect(watermarkStamp(pageW: 10, pageH: 10, pngW: 1, pngH: 1, refFont: 0), isNull);
    });

    test('돌린 상자 계산', () {
      final (w, h) = rotatedBox(100, 20, 0);
      expect(w, closeTo(100, 1e-9));
      expect(h, closeTo(20, 1e-9));
      final (w2, h2) = rotatedBox(100, 20, math.pi / 2);
      expect(w2, closeTo(20, 1e-9));
      expect(h2, closeTo(100, 1e-9));
      final (w3, h3) = rotatedBox(100, 20, kWmAngle);
      expect(w3, closeTo(100 * math.cos(0.6) + 20 * math.sin(0.6), 1e-9));
      expect(h3, closeTo(100 * math.sin(0.6) + 20 * math.cos(0.6), 1e-9));
    });

    test('기준 글꼴: 짧으면 240, 길면 그림 한 변이 3000px 안', () {
      expect(watermarkRefFont(300, 120), 240);
      final f = watermarkRefFont(5000, 120);
      expect(f, lessThan(240));
      final (rw, rh) = rotatedBox(5000 * f / 100, 120 * f / 100, kWmAngle);
      expect(math.max(rw, rh), closeTo(kWmMaxSide, 1e-6));
    });

    test('PDF 워터마크와 같은 상수', () {
      expect(kWmFontScale, 0.12);
      expect(kWmAngle, 0.6);
      expect(kWmOpacity, 0.18);
      expect(kWmGrey, 0x424242);
    });
  });

  group('암호 입력 규칙', () {
    test('영문·숫자·기호 아스키만', () {
      expect(isValidPassword('Abc123!@#~'), isTrue);
      expect(isValidPassword('가나다'), isFalse);
      expect(isValidPassword('a b'), isFalse);
      expect(isValidPassword(''), isFalse);
      expect(isValidPasswordChar(0x21), isTrue);
      expect(isValidPasswordChar(0x7E), isTrue);
      expect(isValidPasswordChar(0x7F), isFalse);
      expect(isValidPasswordChar(0x20), isFalse);
    });

    test('normalizePassword', () {
      expect(normalizePassword(false, 'abc'), isNull);
      expect(normalizePassword(true, ''), isNull);
      expect(normalizePassword(true, 'abc'), 'abc');
      expect(normalizePassword(true, '한글'), isNull);
    });

    test('normalizeWatermark', () {
      expect(normalizeWatermark(false, '사본'), isNull);
      expect(normalizeWatermark(true, '  '), isNull);
      expect(normalizeWatermark(true, ' 사본 '), '사본');
    });
  });

  group('인쇄용 옵션 변환', () {
    test('설정은 그대로, 암호는 빠진다', () {
      final p = toPrintSettings(
          a4: true, pageNumbers: true, watermark: '사본', searchable: false, password: 'secret');
      expect(p.a4, isTrue);
      expect(p.pageNumbers, isTrue);
      expect(p.watermark, '사본');
      expect(p.searchable, isFalse);
      expect(p.password, isNull);
    });

    test('워터마크 없음도 그대로', () {
      final p = toPrintSettings(a4: false, pageNumbers: false, watermark: null, searchable: true);
      expect(p.watermark, isNull);
      expect(p.a4, isFalse);
      expect(p.searchable, isTrue);
    });
  });
}

void fileNameTests() {
  group('safeFileName', () {
    test('금지 문자와 공백', () {
      expect(safeFileName('회의/1차: "초안"?'), '회의-1차-_-초안--');
      expect(safeFileName('a b'), 'a_b');
      expect(safeFileName(r'a\b|c<d>e*f'), 'a-b-c-d-e-f');
    });
    test('빈 이름과 점', () {
      expect(safeFileName(''), '문서');
      expect(safeFileName('  ..  '), '문서');
      expect(safeFileName('x.'), 'x');
      expect(safeFileName('\n\t'), '문서');
    });
    test('길이 제한', () => expect(safeFileName('가' * 300).length, 100));
    test('보통 이름은 그대로', () => expect(safeFileName('스캔 2026-12-02'), '스캔_2026-12-02'));
  });
  group('friendlyIoMessage', () {
    test('종류별 한국어, 영어 원문 없음', () {
      expect(friendlyIoMessage(Exception('No space left on device')), contains('공간'));
      expect(friendlyIoMessage(Exception('Permission denied')), contains('권한'));
      expect(friendlyIoMessage(StateError('xyz'), action: '공유'), '공유하지 못했어요. 다시 시도해 주세요.');
    });
  });
}
