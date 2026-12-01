// 주석 좌표 변환(회전 4방향, 영역 자르기, 복사본)과 선 그리기. 모두 순수 Dart.
// 오차는 '실제 픽셀을 옮겨 보고' 비교한다: 점이 있는 픽셀을 90도씩 돌리거나 잘라서 새 위치를 구한 뒤,
// 좌표 함수가 낸 위치와 얼마나 다른지(픽셀) 잰다. 기준은 0.5픽셀 이내.
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:store_test/annotation_geom.dart';
import 'package:test/test.dart';

/// 편 이미지 W x H 에서 픽셀 (x, y) 가 오른쪽으로 [turns] 번 90도 돌린 뒤 가는 곳과 그때의 이미지 크기.
({int x, int y, int w, int h}) turnPixel(int x, int y, int w, int h, int turns) {
  var cx = x, cy = y, cw = w, ch = h;
  for (var i = 0; i < turns % 4; i++) {
    // 오른쪽 90도: 새 가로 = 옛 세로, (x, y) -> (옛세로-1-y, x)
    final nx = ch - 1 - cy, ny = cx;
    cx = nx;
    cy = ny;
    final t = cw;
    cw = ch;
    ch = t;
  }
  return (x: cx, y: cy, w: cw, h: ch);
}

/// editor_screen.dart 의 _toFlatRect (화면 사각형 → 편 이미지 사각형)를 그대로 옮긴 기준.
(double, double, double, double) editorToFlatRect(double l, double t, double r, double b, int turns) =>
    switch (turns % 4) {
      1 => (t, 1 - r, b, 1 - l),
      2 => (1 - r, 1 - b, 1 - l, 1 - t),
      3 => (1 - b, l, 1 - t, r),
      _ => (l, t, r, b),
    };

void main() {
  group('회전 4방향', () {
    for (final turns in [0, 1, 2, 3]) {
      test('모든 픽셀 turns=$turns 오차 0.5px 이내', () {
        const w = 37, h = 23; // 일부러 정사각형이 아니고 홀수
        var maxErr = 0.0;
        for (var y = 0; y < h; y++) {
          for (var x = 0; x < w; x++) {
            final e = turnPixel(x, y, w, h, turns);
            final v = flatToView(((x + 0.5) / w, (y + 0.5) / h), turns);
            final ex = (v.$1 * e.w - (e.x + 0.5)).abs(), ey = (v.$2 * e.h - (e.y + 0.5)).abs();
            maxErr = math.max(maxErr, math.max(ex, ey));
            // 반대 방향으로 되돌리면 원래 자리
            final b = viewToFlat(v, turns);
            expect(b.$1, closeTo((x + 0.5) / w, 1e-9));
            expect(b.$2, closeTo((y + 0.5) / h, 1e-9));
          }
        }
        print('회전 turns=$turns 최대 오차 ${maxErr.toStringAsExponential(2)} px');
        expect(maxErr, lessThanOrEqualTo(0.5));
      });
    }

    test('turns 가 음수여도 같다 (왼쪽 회전)', () {
      for (final t in [-1, -2, -3, 5, 7]) {
        final a = flatToView((0.3, 0.8), t), b = flatToView((0.3, 0.8), ((t % 4) + 4) % 4);
        expect(a, b);
      }
    });

    test('viewRectToFlat 은 편집 화면의 _toFlatRect 와 같다', () {
      final rnd = math.Random(7);
      for (var i = 0; i < 200; i++) {
        final l = rnd.nextDouble() * 0.5, t = rnd.nextDouble() * 0.5;
        final r = l + 0.1 + rnd.nextDouble() * 0.4, b = t + 0.1 + rnd.nextDouble() * 0.4;
        for (final turns in [0, 1, 2, 3]) {
          final want = editorToFlatRect(l, t, r, b, turns);
          final got = viewRectToFlat((l, t, r - l, b - t), turns);
          expect(got.$1, closeTo(want.$1, 1e-12));
          expect(got.$2, closeTo(want.$2, 1e-12));
          expect(got.$1 + got.$3, closeTo(want.$3, 1e-12));
          expect(got.$2 + got.$4, closeTo(want.$4, 1e-12));
          final back = flatRectToView(got, turns);
          expect(back.$1, closeTo(l, 1e-12));
          expect(back.$2, closeTo(t, 1e-12));
          expect(back.$3, closeTo(r - l, 1e-12));
          expect(back.$4, closeTo(b - t, 1e-12));
        }
      }
    });

    test('글자 상자 놓기: 페이지 회전과 만든 때 회전의 차이만큼 PNG 를 더 돌린다', () {
      final a = Annotation.text(rect: (0.1, 0.2, 0.3, 0.1), turns: 1, png: Uint8List(1));
      expect(textPlacement(a, 1).$1, 0);
      expect(textPlacement(a, 2).$1, 1);
      expect(textPlacement(a, 0).$1, 3);
      expect(textPlacement(a, 3).$1, 2);
      // 같은 회전이면 화면 사각형은 편 이미지 사각형을 그 회전으로 옮긴 것
      final r = textPlacement(a, 1).$2;
      final want = flatRectToView(a.rect!, 1);
      expect(r, want);
    });
  });

  group('영역 자르기·복사본', () {
    const w = 1200, h = 1600;

    Annotation pen(List<(double, double)> pts, {double width = 0.005}) =>
        Annotation.stroke(kind: kAnnPen, color: 0xFF111111, width: width, pts: pts);

    test('cropBoxPx 는 scanner.dart 의 cropNorm 과 같은 식', () {
      final f = File('${Platform.environment['APP_LIB'] ?? '../../lib'}/scanner.dart');
      if (!f.existsSync()) {
        markTestSkipped('앱 lib 이 없음');
        return;
      }
      final src = f.readAsStringSync();
      for (final line in [
        'final x0 = (r[0] * img.cols).round().clamp(0, img.cols - 1);',
        'final y0 = (r[1] * img.rows).round().clamp(0, img.rows - 1);',
        'final x1 = (r[2] * img.cols).round().clamp(x0 + 1, img.cols);',
        'final y1 = (r[3] * img.rows).round().clamp(y0 + 1, img.rows);',
      ]) {
        expect(src.contains(line), true, reason: 'cropNorm 이 바뀌었다: $line');
      }
    });

    test('점 100개: 자른 이미지 안 새 위치가 실제 픽셀 이동과 0.5px 이내', () {
      final rnd = math.Random(3);
      var maxErr = 0.0, n = 0;
      for (var round = 0; round < 40; round++) {
        final l = rnd.nextDouble() * 0.5, t = rnd.nextDouble() * 0.5;
        final box = [l, t, l + 0.1 + rnd.nextDouble() * 0.4, t + 0.1 + rnd.nextDouble() * 0.4];
        final crop = cropBoxPx(w, h, box);
        final (x0, y0, x1, y1) = crop;
        final cw = x1 - x0, ch = y1 - y0;
        for (var k = 0; k < 10; k++) {
          // 상자 안의 임의 픽셀
          final px = x0 + rnd.nextInt(cw), py = y0 + rnd.nextInt(ch);
          final a = pen([((px + 0.5) / w, (py + 0.5) / h)]);
          final c = cropAnnotation(a, w, h, crop)!;
          // 실제 자르기: 픽셀 (px, py) -> (px - x0, py - y0), 중심은 +0.5
          final ex = (c.pts.first.$1 * cw - (px - x0 + 0.5)).abs();
          final ey = (c.pts.first.$2 * ch - (py - y0 + 0.5)).abs();
          maxErr = math.max(maxErr, math.max(ex, ey));
          n++;
        }
      }
      print('영역 자르기·복사본 점 $n개 최대 오차 ${maxErr.toStringAsExponential(2)} px');
      expect(maxErr, lessThanOrEqualTo(0.5));
    });

    test('복사본: 원래 목록은 바뀌지 않고, 상자 안 주석만 새 좌표로', () {
      final inside = pen([(0.3, 0.3), (0.35, 0.32)]);
      final outside = pen([(0.9, 0.9), (0.95, 0.95)]);
      final list = [inside, outside];
      final crop = cropBoxPx(w, h, [0.2, 0.2, 0.6, 0.6]);
      final (kept, removed) = cropAnnotations(list, w, h, crop);
      expect(kept.length, 1);
      expect(removed, 1);
      expect(list.length, 2);
      expect(list.first.pts.first, (0.3, 0.3)); // 원본 좌표 그대로
      expect(identical(list.first, inside), true);
      // (0.3*1200 - 240) / 480 = 0.25
      expect(kept.first.pts.first.$1, closeTo(0.25, 1e-12));
    });

    test('완전히 나간 것만 지운다: 걸친 선은 남고, 밖의 선과 글자 상자는 지워진다', () {
      final crop = cropBoxPx(w, h, [0.2, 0.2, 0.6, 0.6]);
      final across = pen([(0.1, 0.4), (0.7, 0.4)]); // 상자를 가로지름 (끝점은 둘 다 밖)
      final touching = pen([(0.05, 0.4), (0.19, 0.4)], width: 0.1); // 굵어서 가장자리에 닿음
      final away = pen([(0.05, 0.05), (0.1, 0.1)]);
      final txtOut = Annotation.text(rect: (0.7, 0.7, 0.1, 0.1), turns: 0, png: Uint8List(1));
      final txtPart = Annotation.text(rect: (0.15, 0.3, 0.1, 0.05), turns: 0, png: Uint8List(1));
      final (kept, removed) = cropAnnotations([across, touching, away, txtOut, txtPart], w, h, crop);
      expect(removed, 2);
      expect(kept.length, 3);
      expect(kept[0].pts.length, 2);
      expect(kept[2].isText, true);
    });

    test('선 굵기: 자른 뒤에도 픽셀 굵기가 같다', () {
      final a = pen([(0.3, 0.3), (0.4, 0.4)], width: 0.006);
      final crop = cropBoxPx(w, h, [0.2, 0.2, 0.6, 0.6]);
      final c = cropAnnotation(a, w, h, crop)!;
      final cw = crop.$3 - crop.$1;
      expect(c.width * cw, closeTo(a.width * w, 1e-9));
    });

    test('글자 상자: 자른 뒤에도 픽셀 크기가 같다', () {
      final a = Annotation.text(rect: (0.3, 0.4, 0.2, 0.05), turns: 2, png: Uint8List.fromList([1, 2]));
      final crop = cropBoxPx(w, h, [0.2, 0.2, 0.6, 0.8]);
      final c = cropAnnotation(a, w, h, crop)!;
      final cw = crop.$3 - crop.$1, ch = crop.$4 - crop.$2;
      expect(c.rect!.$3 * cw, closeTo(a.rect!.$3 * w, 1e-9));
      expect(c.rect!.$4 * ch, closeTo(a.rect!.$4 * h, 1e-9));
      expect(c.rect!.$1 * cw, closeTo(a.rect!.$1 * w - crop.$1, 1e-9));
      expect(c.turns, 2);
      expect(c.png, [1, 2]);
    });

    test('회전된 페이지에서 고른 영역도 편 이미지 기준으로 맞는다 (4방향)', () {
      // 화면(회전 뒤)에서 영역을 고르면 _toFlatRect 로 편 이미지 영역이 된다. 그 안의 화면 점이 자른 뒤에도 같은 자리인지.
      final rnd = math.Random(11);
      for (final turns in [0, 1, 2, 3]) {
        final vw = turns.isOdd ? h : w, vh = turns.isOdd ? w : h;
        var maxErr = 0.0;
        for (var i = 0; i < 50; i++) {
          final vl = rnd.nextDouble() * 0.5, vt = rnd.nextDouble() * 0.5;
          final vr = vl + 0.1 + rnd.nextDouble() * 0.4, vb = vt + 0.1 + rnd.nextDouble() * 0.4;
          final fr = viewRectToFlat((vl, vt, vr - vl, vb - vt), turns);
          final crop = cropBoxPx(w, h, [fr.$1, fr.$2, fr.$1 + fr.$3, fr.$2 + fr.$4]);
          final (x0, y0, x1, y1) = crop;
          // 화면의 임의 점 (영역 안)
          final vp = (vl + (vr - vl) * rnd.nextDouble(), vt + (vb - vt) * rnd.nextDouble());
          final fp = viewToFlat(vp, turns);
          final a = pen([fp]);
          final c = cropAnnotation(a, w, h, crop);
          if (c == null) continue; // 반올림으로 경계 밖이 된 점
          // 자른 편 이미지(cw x ch)를 turns 만큼 돌린 화면에서의 위치 (픽셀)
          final cw = x1 - x0, ch = y1 - y0;
          final v2 = flatToView(c.pts.first, turns);
          final dw = turns.isOdd ? ch : cw, dh = turns.isOdd ? cw : ch;
          final px = v2.$1 * dw, py = v2.$2 * dh;
          // 기대: 원래 화면의 점에서 화면 영역 왼쪽 위(자른 상자가 화면에서 놓인 모서리)를 뺀 값
          // 화면 영역의 왼쪽 위 모서리는 반올림된 정수 상자를 화면으로 옮겨서 구한다.
          final tl = flatRectToView((x0 / w, y0 / h, cw / w, ch / h), turns);
          final ex = (vp.$1 * vw - tl.$1 * vw - px).abs(), ey = (vp.$2 * vh - tl.$2 * vh - py).abs();
          maxErr = math.max(maxErr, math.max(ex, ey));
        }
        print('영역 자르기 turns=$turns (화면 기준 점) 최대 오차 ${maxErr.toStringAsExponential(2)} px');
        expect(maxErr, lessThanOrEqualTo(0.5));
      }
    });
  });

  group('기울기 보정 변환식', () {
    test('각도 0이면 그대로, 중심은 고정, +a 다음 -a 하면 원래대로', () {
      const w = 1000, h = 1400;
      expect(rotatePoint((0.3, 0.7), 0, w, h).$1, closeTo(0.3, 1e-12));
      final c = rotatePoint((0.5, 0.5), 3.7, w, h);
      expect(c.$1, closeTo(0.5, 1e-12));
      expect(c.$2, closeTo(0.5, 1e-12));
      final p = rotatePoint(rotatePoint((0.2, 0.9), 2.4, w, h), -2.4, w, h);
      expect(p.$1, closeTo(0.2, 1e-9));
      expect(p.$2, closeTo(0.9, 1e-9));
    });

    test('OpenCV 와 같은 방향: 양수 각도는 반시계 (오른쪽 점이 위로)', () {
      // getRotationMatrix2D 는 양수 각도가 반시계. 이미지 좌표(y 아래)에서 중심 오른쪽 점은 위(y 감소)로 간다.
      final p = rotatePoint((0.9, 0.5), 5, 1000, 1000);
      expect(p.$2, lessThan(0.5));
    });

    test('rotateAnnotations: 선은 점마다, 글자 상자는 중심만', () {
      final a = Annotation.stroke(kind: kAnnPen, color: 1, width: 0.005, pts: [(0.1, 0.2), (0.8, 0.9)]);
      final t = Annotation.text(rect: (0.4, 0.4, 0.2, 0.1), turns: 1, png: Uint8List(1));
      final r = rotateAnnotations([a, t], 2.0, 1000, 1400);
      expect(r[0].pts.length, 2);
      expect(r[0].width, 0.005);
      expect(r[1].rect!.$3, 0.2);
      expect(r[1].rect!.$4, 0.1);
      expect(r[1].turns, 1);
      final c = rotatePoint((0.5, 0.45), 2.0, 1000, 1400);
      expect(r[1].rect!.$1 + 0.1, closeTo(c.$1, 1e-12));
      expect(r[1].rect!.$2 + 0.05, closeTo(c.$2, 1e-12));
    });
  });

  group('선 그리기 (paintStrokes)', () {
    Uint8List white(int w, int h) => Uint8List(w * h * 3)..fillRange(0, w * h * 3, 255);
    (int, int, int) px(Uint8List b, int w, int x, int y) {
      final i = (y * w + x) * 3;
      return (b[i], b[i + 1], b[i + 2]); // B, G, R
    }

    test('펜: 선 위는 색, 먼 곳은 흰색, 가장자리는 부드럽다', () {
      const w = 200, h = 100;
      final img = white(w, h);
      paintStrokes(img, w, h, 0, [
        Annotation.stroke(kind: kAnnPen, color: 0xFFC62828, width: 0.05, pts: [(0.1, 0.5), (0.9, 0.5)]),
      ]);
      // 굵기 0.05*200 = 10px. 가운데 줄 y=50 근처
      expect(px(img, w, 100, 50), (0x28, 0x28, 0xC6)); // BGR 로 (R=C6 G=28 B=28)
      expect(px(img, w, 100, 46), (0x28, 0x28, 0xC6));
      expect(px(img, w, 100, 30), (255, 255, 255));
      expect(px(img, w, 5, 50), (255, 255, 255)); // 시작점 왼쪽 먼 곳
      // 선 끝은 둥글다: 끝점에서 반지름 안쪽은 칠해짐
      expect(px(img, w, 20 - 3, 50).$1, lessThan(200));
    });

    test('펜 한 점도 점이 찍힌다', () {
      const w = 100, h = 100;
      final img = white(w, h);
      paintStrokes(img, w, h, 0, [Annotation.stroke(kind: kAnnPen, color: 0xFF111111, width: 0.1, pts: [(0.5, 0.5)])]);
      expect(px(img, w, 50, 50).$1, lessThan(40));
      expect(px(img, w, 50, 70), (255, 255, 255));
    });

    test('회전: 화면이 90도 돌아도 점은 편 이미지의 같은 자리에 그려진다', () {
      // 편 이미지 100 x 60. 편 이미지 점 (0.2, 0.5) = 픽셀 (20, 30).
      // turns=1 화면은 60 x 100, 점은 (60-1-30, 20) 근처 = (29.5, 20)
      const fw = 100, fh = 60;
      for (final turns in [0, 1, 2, 3]) {
        final pw = turns.isOdd ? fh : fw, ph = turns.isOdd ? fw : fh;
        final img = white(pw, ph);
        paintStrokes(img, pw, ph, turns,
            [Annotation.stroke(kind: kAnnPen, color: 0xFF000000, width: 0.04, pts: [(0.2, 0.5)])]);
        final e = turnPixel(20, 30, fw, fh, turns);
        // 점 중심 (20.5, 30.5) 의 화면 위치 근처가 어둡다
        expect(px(img, pw, e.x, e.y).$1, lessThan(60), reason: 'turns=$turns');
        // 굵기는 편 이미지 너비(100) 기준이라 화면이 돌아도 4px 지름
        var dark = 0;
        for (var i = 0; i < pw * ph; i++) {
          if (img[i * 3] < 128) dark++;
        }
        expect(dark, inInclusiveRange(8, 20), reason: 'turns=$turns 지름 4px 원 넓이 약 12.6');
      }
    });

    test('형광펜: 흰 종이는 색이 입혀지고 검은 글씨는 그대로 보인다', () {
      const w = 100, h = 40;
      final img = white(w, h);
      // 글씨 줄: 검은 가로줄
      for (var x = 10; x < 90; x++) {
        for (var y = 19; y < 22; y++) {
          final i = (y * w + x) * 3;
          img[i] = img[i + 1] = img[i + 2] = 0;
        }
      }
      paintStrokes(img, w, h, 0, [
        Annotation.stroke(kind: kAnnHighlighter, color: 0xFFFFEE58, width: 0.2, pts: [(0.1, 0.5), (0.9, 0.5)]),
      ]);
      final paper = px(img, w, 50, 12); // 흰 종이 위
      expect(paper, (0x58, 0xEE, 0xFF)); // BGR: 노랑
      expect(px(img, w, 50, 20), (0, 0, 0)); // 글씨는 검정 그대로
      expect(px(img, w, 50, 38), (255, 255, 255)); // 형광펜 밖
    });

    test('범위 밖 점이 있어도 터지지 않는다 (잘린 뒤 남은 선)', () {
      const w = 80, h = 60;
      final img = white(w, h);
      paintStrokes(img, w, h, 0, [
        Annotation.stroke(kind: kAnnPen, color: 0xFF000000, width: 0.05, pts: [(-0.5, 0.5), (1.5, 0.5), (0.5, 3.0)]),
        Annotation.stroke(kind: kAnnPen, color: 0xFF000000, width: 0.05, pts: [(-2, -2), (-1, -1)]),
      ]);
      expect(px(img, w, 40, 30).$1, lessThan(60));
    });
  });
}
