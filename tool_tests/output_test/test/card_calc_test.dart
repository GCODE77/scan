import 'package:output_test/card_calc.dart';
import 'package:test/test.dart';

void main() {
  group('looksLikeCard', () {
    test('국제 규격과 국내 규격 명함은 명함으로 본다', () {
      expect(looksLikeCard(856, 540), isTrue);
      expect(looksLikeCard(900, 500), isTrue);
      expect(looksLikeCard(500, 900), isTrue); // 세로 명함
    });
    test('A4 와 정사각형은 명함이 아니다', () {
      expect(looksLikeCard(2100, 2970), isFalse); // 1.414
      expect(looksLikeCard(1000, 1000), isFalse);
      expect(looksLikeCard(0, 100), isFalse);
    });
    test('경계 바로 안과 밖', () {
      expect(looksLikeCard(1470, 1000), isTrue); // 1.47
      expect(looksLikeCard(1430, 1000), isFalse); // 1.43
      expect(looksLikeCard(1950, 1000), isTrue); // 1.95
      expect(looksLikeCard(2100, 1000), isFalse); // 2.1 (영수증 조각 등)
    });
  });

  group('pickCardIndex', () {
    test('빈 목록은 -1', () => expect(pickCardIndex([]), -1));
    test('명함 모양이 더 작아도 명함 모양을 고른다', () {
      expect(pickCardIndex([(2000, 2000), (900, 500)]), 1);
    });
    test('명함 모양끼리는 큰 것', () {
      expect(pickCardIndex([(450, 250), (900, 500), (300, 180)]), 1);
    });
    test('명함 모양이 없으면 가장 큰 것', () {
      expect(pickCardIndex([(100, 100), (2100, 2970), (500, 500)]), 1);
    });
  });

  group('cardGuideRect', () {
    test('세로 화면: 가로 여백을 두고 명함 비율, 가운데', () {
      final g = cardGuideRect(1000, 2000);
      expect(g.width, closeTo(840, 1e-9));
      expect(g.width / g.height, closeTo(kCardRatio, 1e-9));
      expect(g.top + g.height / 2, closeTo(1000, 1e-9));
      expect(g.left, closeTo(80, 1e-9));
    });
    test('가로로 납작한 화면은 세로에 맞춘다', () {
      final g = cardGuideRect(2000, 600);
      expect(g.height, closeTo(600 * 0.84, 1e-9));
      expect(g.width / g.height, closeTo(kCardRatio, 1e-9));
      expect(g.left + g.width / 2, closeTo(1000, 1e-9));
    });
  });
}
