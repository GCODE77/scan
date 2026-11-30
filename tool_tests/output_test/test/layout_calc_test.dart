import 'package:output_test/layout_calc.dart';
import 'package:test/test.dart';

bool overlap(Placed a, Placed b) =>
    a.x < b.right - 1e-6 && b.x < a.right - 1e-6 && a.y < b.bottom - 1e-6 && b.y < a.bottom - 1e-6;

void main() {
  const mm = kPtPerMm;
  group('콜라주 격자', () {
    test('4장은 2x2, 9장은 3x3', () {
      expect(collageGrid(4, 0.7), (2, 2));
      expect(collageGrid(9, 1.5), (3, 3));
    });
    test('2장·6장은 세로 문서와 가로 문서가 서로 다른 방향', () {
      expect(collageGrid(2, 0.707) == collageGrid(2, 1.4), isFalse);
      expect(collageGrid(6, 0.5) == collageGrid(6, 1.4), isFalse);
    });
    test('2·4·6·9 밖은 거부', () {
      expect(() => collageGrid(5, 1), throwsArgumentError);
    });
  });

  group('콜라주 배치', () {
    for (final n in kCollageCounts) {
      test('$n칸: 겹침 없음, 여백 10mm 이상, 비율 유지, A4 안', () {
        final sizes = [for (var i = 0; i < n; i++) (i.isEven ? 3000 : 1500, i.isEven ? 4200 : 2000)];
        final cells = collageLayout(sizes, n);
        expect(cells.length, n);
        for (var i = 0; i < n; i++) {
          final a = cells[i]!;
          expect(a.x, greaterThanOrEqualTo(10 * mm - 1e-6));
          expect(a.y, greaterThanOrEqualTo(10 * mm - 1e-6));
          expect(a.right, lessThanOrEqualTo(kA4W - 10 * mm + 1e-6));
          expect(a.bottom, lessThanOrEqualTo(kA4H - 10 * mm + 1e-6));
          expect(a.w / a.h, closeTo(sizes[i].$1 / sizes[i].$2, 1e-9));
          for (var j = i + 1; j < n; j++) {
            expect(overlap(a, cells[j]!), isFalse, reason: '$i,$j 겹침');
          }
        }
      });
    }
    test('4장 같은 세로 페이지는 2x2이고 칸 사이가 4mm 이상', () {
      final c = collageLayout(List.filled(4, (2100, 2970)), 4);
      expect(c[1]!.x, greaterThan(c[0]!.right));
      expect(c[2]!.y, greaterThan(c[0]!.bottom));
      expect(c[1]!.x - c[0]!.right, greaterThanOrEqualTo(4 * mm - 1e-6));
      expect(c[0]!.y, closeTo(c[1]!.y, 1e-6));
    });
    test('장수가 모자라면 남는 칸은 null', () {
      final c = collageLayout(List.filled(3, (600, 850)), 4);
      expect(c.where((e) => e == null).length, 1);
      expect(c[3], isNull);
      expect(collageLayout([], 6).every((e) => e == null), isTrue);
    });
    test('칸보다 많으면 거부', () {
      expect(() => collageLayout(List.filled(5, (1, 1)), 4), throwsArgumentError);
    });
    test('극단 비율(아주 긴 사진)도 칸 안', () {
      final c = collageLayout([(100, 6000), (6000, 100), (1, 1), (50, 50)], 4);
      for (final e in c) {
        expect(e!.w, greaterThan(0));
        expect(e.h, greaterThan(0));
        expect(e.right, lessThanOrEqualTo(kA4W - 10 * mm + 1e-6));
      }
    });
    test('나누기: 11장을 4칸씩은 3장, 0장은 없음', () {
      expect(collageChunks(11, 4), [(0, 4), (4, 8), (8, 11)]);
      expect(collageChunks(0, 4), isEmpty);
      expect(collageChunks(2, 9), [(0, 2)]);
    });
    test('JPG 캔버스: 300dpi 는 긴 변 3508, maxSide 2200 은 비율 A4', () {
      expect(collageCanvasPx(null), (2480, 3508));
      final (w, h) = collageCanvasPx(2200);
      expect(h, 2200);
      expect(w / h, closeTo(kA4W / kA4H, 0.001));
    });
  });

  group('ID 카드', () {
    test('상자는 85.6x54mm, A4 안, 위아래 겹침 없음, 가로 가운데', () {
      final b = idCardBoxes();
      expect(b.length, 2);
      for (final x in b) {
        expect(x.w / mm, closeTo(85.6, 1e-9));
        expect(x.h / mm, closeTo(54, 1e-9));
        expect(x.x + x.w / 2, closeTo(kA4W / 2, 1e-9));
        expect(x.bottom, lessThan(kA4H));
      }
      expect(b[1].y, greaterThan(b[0].bottom));
      expect(overlap(b[0], b[1]), isFalse);
    });
    test('카드 비율 사진은 상자를 꽉 채우고 안내 없음', () {
      final box = idCardBoxes()[0];
      final f = idCardFit(856, 540, box);
      expect(f.fill, isTrue);
      expect(f.needsCrop, isFalse);
      expect(f.rotated, isFalse);
      expect(f.rect.w, closeTo(box.w, 1e-9));
    });
    test('5% 안 오차는 꽉 채움, 넘으면 안내', () {
      final box = idCardBoxes()[0];
      expect(idCardFit(1620, 1000, box).needsCrop, isFalse);
      expect(idCardFit(1200, 900, box).needsCrop, isTrue);
      expect(idCardFit(2000, 1000, box).needsCrop, isTrue);
    });
    test('넓게 찍힌 사진은 비율 유지로 상자 안에 들어가고 밖으로 안 나감', () {
      final box = idCardBoxes()[0];
      final f = idCardFit(1200, 900, box);
      expect(f.fill, isFalse);
      expect(f.rect.w / f.rect.h, closeTo(1200 / 900, 1e-9));
      expect(f.rect.x, greaterThanOrEqualTo(box.x - 1e-9));
      expect(f.rect.right, lessThanOrEqualTo(box.right + 1e-9));
      expect(f.rect.y, greaterThanOrEqualTo(box.y - 1e-9));
      expect(f.rect.bottom, lessThanOrEqualTo(box.bottom + 1e-9));
    });
    test('세로 사진은 돌려서 넣는다', () {
      final f = idCardFit(540, 856, idCardBoxes()[1]);
      expect(f.rotated, isTrue);
      expect(f.fill, isTrue);
      expect(f.needsCrop, isFalse);
    });
  });
}
