import 'package:output_test/edit_calc.dart';
import 'package:test/test.dart';

void main() {
  group('수동 회전 각도', () {
    test('0.1도 단위로 반올림', () {
      expect(normalizeRotation(1.234), 1.2);
      expect(normalizeRotation(-0.06), -0.1);
      expect(normalizeRotation(0.04), 0.0);
    });
    test('-45~45 밖은 잘라낸다', () {
      expect(normalizeRotation(60), 45);
      expect(normalizeRotation(-99.9), -45);
    });
    test('숫자가 아니면 0', () {
      expect(normalizeRotation(double.nan), 0);
      expect(normalizeRotation(double.infinity), 0);
    });
    test('음의 0 은 0', () {
      expect(normalizeRotation(-0.01).isNegative, isFalse);
    });
    test('90도 누적은 0~3', () {
      expect(normalizeQuarter(-1), 3);
      expect(normalizeQuarter(5), 1);
      expect(normalizeQuarter(4), 0);
    });
  });

  group('모자이크 블록 크기', () {
    test('가운데 단계는 예전 고정값(짧은 변의 20%)과 같다', () {
      expect(mosaicBlockSize(500, 300), 60);
      expect(mosaicBlockSize(500, 300, kMosaicDefaultLevel), 60);
    });
    test('단계가 올라갈수록 커지고, 약은 최소 12', () {
      final sizes = [for (var l = 1; l <= kMosaicLevels; l++) mosaicBlockSize(1000, 800, l)];
      for (var i = 1; i < sizes.length; i++) {
        expect(sizes[i], greaterThan(sizes[i - 1]));
      }
      expect(mosaicBlockSize(60, 60, 1), 12);
    });
    test('영역보다 크지 않다', () {
      expect(mosaicBlockSize(10, 10, 5), 10);
      expect(mosaicBlockSize(8, 200, 5), 8);
    });
    test('범위 밖 단계와 빈 영역은 안전', () {
      expect(mosaicBlockSize(500, 300, 99), mosaicBlockSize(500, 300, 5));
      expect(mosaicBlockSize(500, 300, -3), mosaicBlockSize(500, 300, 1));
      expect(mosaicBlockSize(0, 300), 1);
    });
  });

  group('워터마크 위치', () {
    test('가운데 점에 놓이고 가로세로비 유지', () {
      final r = watermarkPlacement(pageW: 2000, pageH: 3000, pngW: 800, pngH: 400, widthFrac: 0.5, cx: 0.5, cy: 0.5);
      expect(r.width, 0.5);
      expect(r.height * 3000, closeTo(0.5 * 2000 / 2, 1e-9));
      expect(r.left + r.width / 2, closeTo(0.5, 1e-9));
      expect(r.top + r.height / 2, closeTo(0.5, 1e-9));
    });
    test('가장자리로 끌어도 페이지 안에 머문다', () {
      final r = watermarkPlacement(pageW: 1000, pageH: 1000, pngW: 100, pngH: 100, widthFrac: 0.4, cx: 0, cy: 1.2);
      expect(r.left, 0);
      expect(r.top + r.height, closeTo(1, 1e-9));
    });
    test('세로로 너무 길면 페이지 안으로 줄인다', () {
      final r = watermarkPlacement(pageW: 1000, pageH: 500, pngW: 100, pngH: 400, widthFrac: 0.9, cx: 0.5, cy: 0.5);
      expect(r.height, lessThanOrEqualTo(1));
      expect(r.width * 1000 / (r.height * 500), closeTo(100 / 400, 1e-9));
    });
  });
}
