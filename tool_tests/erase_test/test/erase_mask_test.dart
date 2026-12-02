import 'dart:typed_data';

import 'package:erase_test/erase_mask.dart';
import 'package:test/test.dart';

void main() {
  test('maskGrid: 긴 변 1200 이하로 줄이고 비율 유지', () {
    expect(maskGrid(4000, 3000), (1200, 900));
    expect(maskGrid(3000, 4000), (900, 1200));
    expect(maskGrid(800, 600), (800, 600)); // 작으면 그대로
    expect(maskGrid(1, 5000), (1, 1200)); // 극단 비율도 0 이 되지 않는다
  });

  test('maskRect: 모서리 순서와 무관, 범위 밖은 잘림', () {
    const gw = 20, gh = 10;
    final a = Uint8List(gw * gh), b = Uint8List(gw * gh);
    maskRect(a, gw, gh, 3, 2, 7, 5);
    maskRect(b, gw, gh, 7, 5, 3, 2);
    expect(a, b);
    expect(a[2 * gw + 3], 255);
    expect(a[5 * gw + 7], 255);
    expect(a[1 * gw + 3], 0);
    expect(a[2 * gw + 8], 0);
    final c = Uint8List(gw * gh);
    maskRect(c, gw, gh, -50, -50, 500, 500); // 전체
    expect(maskCount(c), gw * gh);
  });

  test('maskStroke: 점 하나는 원, 끝점 사이가 끊기지 않음', () {
    const gw = 100, gh = 60;
    final m = Uint8List(gw * gh);
    maskStroke(m, gw, gh, [(50.0, 30.0)], 5);
    final n = maskCount(m);
    expect(n, inInclusiveRange(70, 90)); // 반지름 5 원 ~ 78.5
    expect(m[30 * gw + 50], 255);
    expect(m[30 * gw + 57], 0);

    final l = Uint8List(gw * gh);
    maskStroke(l, gw, gh, [(10.0, 10.0), (90.0, 50.0)], 3); // 먼 두 점
    for (var t = 0; t <= 20; t++) {
      final x = (10 + 80 * t / 20).round(), y = (10 + 40 * t / 20).round();
      expect(l[y * gw + x], 255, reason: '선 위 t=$t');
    }
    expect(l[55 * gw + 5], 0);
  });

  test('maskStroke: 화면 밖 점도 죽지 않는다', () {
    const gw = 30, gh = 30;
    final m = Uint8List(gw * gh);
    maskStroke(m, gw, gh, [(-10.0, -10.0), (100.0, 15.0), (15.0, 100.0)], 4);
    expect(maskCount(m), greaterThan(0));
    maskStroke(m, gw, gh, [], 4); // 빈 목록
  });

  test('maskUnion, maskCount', () {
    final a = Uint8List.fromList([0, 255, 0, 0]);
    final b = Uint8List.fromList([255, 255, 0, 0]);
    maskUnion(a, b);
    expect(a, [255, 255, 0, 0]);
    expect(maskCount(a), 2);
  });
}
