import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'annotation_geom.dart';
import 'theme.dart';

/// 손글씨·형광펜·글자 상자를 넣는 화면.
/// 한 손가락으로 그리거나 글자 위치를 누르고, 두 손가락으로 확대·이동한다 (확대한 채로도 그릴 수 있다).
/// 돌려주는 값은 이번에 새로 넣은 주석들 (편 이미지 기준 0~1 좌표). 취소하면 null.
class AnnotateScreen extends StatefulWidget {
  const AnnotateScreen({
    super.key,
    required this.image,
    required this.turns,
    required this.flatW,
    required this.flatH,
  });

  /// 지금 화면에 보이는 페이지 이미지 (회전 반영)
  final Uint8List image;
  final int turns;

  /// 편 이미지(회전 전) 픽셀 크기
  final int flatW;
  final int flatH;

  @override
  State<AnnotateScreen> createState() => _AnnotateScreenState();
}

enum _Mode { pen, highlighter, text }

const _penColors = [0xFF111111, 0xFF1A3FB5, 0xFFC62828];
const _hlColors = [0xFFFFEE58, 0xFF9CCC65, 0xFFFF80AB];

/// 펜 굵기 (편 이미지 너비 비율): 가늘게·보통·굵게
const _penWidths = [0.0025, 0.005, 0.009];

/// 형광펜 굵기
const _hlWidth = 0.022;

/// 글자 크기 (편 이미지 너비 비율): 작게·보통·크게
const _textSizes = [0.025, 0.04, 0.06];

class _AnnotateScreenState extends State<AnnotateScreen> {
  _Mode _mode = _Mode.pen;
  int _penColor = 0, _hlColor = 0, _penWidth = 1, _textSize = 1;

  /// 이번에 새로 넣은 주석들과 글자 상자의 화면용 그림
  final List<Annotation> _items = [];
  final Map<Annotation, ui.Image> _textImgs = {};

  /// 그리는 중인 선 (화면 기준 0~1 좌표)
  List<(double, double)>? _cur;

  Matrix4 _m = Matrix4.identity();
  final Map<int, Offset> _ptrs = {};
  bool _pinching = false;
  Offset _prevFocal = Offset.zero;
  double _prevDist = 1;
  Offset? _tapStart;
  Size _viewport = Size.zero;

  int get _vw => widget.turns % 2 == 0 ? widget.flatW : widget.flatH;
  int get _vh => widget.turns % 2 == 0 ? widget.flatH : widget.flatW;

  /// 보이는 이미지가 놓인 사각형 (화면 영역 안, 가운데 맞춤)
  Rect get _rect {
    final v = _viewport;
    const pad = 8.0;
    final s = math.min((v.width - pad * 2) / _vw, (v.height - pad * 2) / _vh);
    final w = _vw * s, h = _vh * s;
    return Rect.fromLTWH((v.width - w) / 2, (v.height - h) / 2, w, h);
  }

  bool get _zoomed => _m.getMaxScaleOnAxis() > 1.01;

  /// 손가락 위치(화면) → 이미지 안 0~1 좌표 (확대·이동 반영)
  (double, double) _toNorm(Offset screen) {
    final inv = Matrix4.tryInvert(_m) ?? Matrix4.identity();
    final sc = MatrixUtils.transformPoint(inv, screen);
    final r = _rect;
    return (((sc.dx - r.left) / r.width).clamp(0.0, 1.0), ((sc.dy - r.top) / r.height).clamp(0.0, 1.0));
  }

  @override
  void dispose() {
    for (final im in _textImgs.values) {
      im.dispose();
    }
    super.dispose();
  }

  // ── 손가락 처리 ──

  void _down(PointerDownEvent e) {
    _ptrs[e.pointer] = e.localPosition;
    if (_ptrs.length == 1) {
      if (_mode == _Mode.text) {
        _tapStart = e.localPosition;
      } else {
        setState(() => _cur = [_toNorm(e.localPosition)]);
      }
    } else if (_ptrs.length == 2) {
      // 두 번째 손가락이 닿으면 그리던 선은 버리고 확대·이동으로 바꾼다
      _cur = null;
      _tapStart = null;
      _pinching = true;
      final (a, b) = _twoPtrs();
      _prevFocal = (a + b) / 2;
      _prevDist = math.max(1, (a - b).distance);
      setState(() {});
    }
  }

  (Offset, Offset) _twoPtrs() {
    final v = _ptrs.values.toList();
    return (v[0], v[1]);
  }

  void _move(PointerMoveEvent e) {
    if (!_ptrs.containsKey(e.pointer)) return;
    _ptrs[e.pointer] = e.localPosition;
    if (_pinching) {
      if (_ptrs.length < 2) return;
      final (a, b) = _twoPtrs();
      final focal = (a + b) / 2, dist = math.max(1.0, (a - b).distance);
      _pinch(_prevFocal, focal, dist / _prevDist);
      _prevFocal = focal;
      _prevDist = dist;
    } else if (_cur != null && _ptrs.length == 1) {
      final n = _toNorm(e.localPosition);
      final last = _cur!.last;
      final r = _rect;
      // 너무 촘촘한 점은 건너뛴다 (화면 1픽셀 미만)
      final d = math.sqrt(math.pow((n.$1 - last.$1) * r.width, 2) + math.pow((n.$2 - last.$2) * r.height, 2));
      if (d * _m.getMaxScaleOnAxis() >= 1.0) setState(() => _cur!.add(n));
    } else if (_tapStart != null && (e.localPosition - _tapStart!).distance > 14) {
      _tapStart = null; // 끌었으면 글자 위치를 누른 것이 아니다
    }
  }

  void _up(PointerEvent e) {
    final pos = _ptrs.remove(e.pointer);
    if (_pinching) {
      if (_ptrs.isEmpty) _pinching = false;
      return;
    }
    if (_cur != null) {
      final pts = _cur!;
      _cur = null;
      if (e is PointerUpEvent) _finishStroke(pts);
      setState(() {});
    } else if (_tapStart != null) {
      final at = _tapStart;
      _tapStart = null;
      if (e is PointerUpEvent && at != null && pos != null) _placeText(pos);
    }
  }

  void _pinch(Offset f0, Offset f1, double ds) {
    final cur = _m.getMaxScaleOnAxis();
    final target = (cur * ds).clamp(1.0, 8.0);
    final k = target / cur;
    var m = Matrix4.translationValues(f1.dx, f1.dy, 0) *
        Matrix4.diagonal3Values(k, k, 1) *
        Matrix4.translationValues(-f0.dx, -f0.dy, 0) *
        _m;
    // 이미지가 화면 밖으로 사라지지 않게 이동 범위를 제한
    final s = m.getMaxScaleOnAxis();
    if (s <= 1.001) {
      m = Matrix4.identity();
    } else {
      m.storage[12] = m.storage[12].clamp(_viewport.width * (1 - s), 0.0);
      m.storage[13] = m.storage[13].clamp(_viewport.height * (1 - s), 0.0);
    }
    setState(() => _m = m);
  }

  // ── 주석 만들기 ──

  void _finishStroke(List<(double, double)> view) {
    final hl = _mode == _Mode.highlighter;
    HapticFeedback.selectionClick();
    _items.add(Annotation.stroke(
      kind: hl ? kAnnHighlighter : kAnnPen,
      color: hl ? _hlColors[_hlColor] : _penColors[_penColor],
      width: hl ? _hlWidth : _penWidths[_penWidth],
      pts: [for (final p in view) viewToFlat(p, widget.turns)],
    ));
  }

  Future<void> _placeText(Offset screen) async {
    final center = _toNorm(screen);
    final res = await showDialog<(String, int)>(
      context: context,
      builder: (d) {
        final c = TextEditingController();
        var size = _textSize;
        return StatefulBuilder(
          builder: (d, setD) => AlertDialog(
            title: const Text('글자 넣기'),
            content: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(
                controller: c,
                autofocus: true,
                minLines: 1,
                maxLines: 4,
                decoration: const InputDecoration(hintText: '넣을 글자를 입력하세요'),
              ),
              const SizedBox(height: 14),
              SegmentedButton<int>(
                segments: const [
                  ButtonSegment(value: 0, label: Text('작게')),
                  ButtonSegment(value: 1, label: Text('보통')),
                  ButtonSegment(value: 2, label: Text('크게')),
                ],
                selected: {size},
                onSelectionChanged: (v) => setD(() => size = v.first),
              ),
            ]),
            actions: [
              TextButton(onPressed: () => Navigator.pop(d), child: const Text('취소')),
              FilledButton(
                  onPressed: () => Navigator.pop(d, (c.text.trim(), size)), child: const Text('넣기')),
            ],
          ),
        );
      },
    );
    if (res == null || res.$1.isEmpty || !mounted) return;
    _textSize = res.$2;
    final fontPx = _textSizes[res.$2] * widget.flatW;
    final pad = fontPx * 0.25;
    final maxW = _vw * 0.9 - pad * 2;
    final tp = TextPainter(
      text: TextSpan(
          text: res.$1,
          style: TextStyle(color: Color(_penColors[_penColor]), fontSize: fontPx, height: 1.25, fontWeight: FontWeight.w500)),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: maxW);
    final w = (tp.width + pad * 2).ceil(), h = (tp.height + pad * 2).ceil();
    final rec = ui.PictureRecorder();
    tp.paint(Canvas(rec), Offset(pad, pad));
    final img = await rec.endRecording().toImage(w, h);
    final bytes = (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
    if (!mounted) {
      img.dispose();
      return;
    }
    // 화면 기준 사각형 (누른 곳이 가운데, 이미지 밖으로 나가지 않게)
    final rw = math.min(1.0, w / _vw), rh = math.min(1.0, h / _vh);
    final l = (center.$1 - rw / 2).clamp(0.0, 1 - rw), t = (center.$2 - rh / 2).clamp(0.0, 1 - rh);
    final a = Annotation.text(
        rect: viewRectToFlat((l, t, rw, rh), widget.turns), turns: widget.turns, png: Uint8List.fromList(bytes));
    HapticFeedback.selectionClick();
    setState(() {
      _items.add(a);
      _textImgs[a] = img;
    });
  }

  void _undo() {
    if (_items.isEmpty) return;
    setState(() {
      final a = _items.removeLast();
      _textImgs.remove(a)?.dispose();
    });
  }

  Future<void> _close() async {
    if (_items.isEmpty) {
      Navigator.pop(context);
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('그만할까요?'),
        content: Text('방금 넣은 ${_items.length}개를 저장하지 않고 닫아요.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('계속 쓰기')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('닫기')),
        ],
      ),
    );
    if (ok == true && mounted) Navigator.pop(context);
  }

  // ── 화면 ──

  @override
  Widget build(BuildContext context) {
    const bg = AppColors.bg;
    return PopScope(
      canPop: _items.isEmpty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close();
      },
      child: Scaffold(
        backgroundColor: bg,
        appBar: AppBar(
          backgroundColor: bg,
          foregroundColor: Colors.white,
          title: const Text('손글씨·글자'),
          leading: IconButton(icon: const Icon(Icons.close_rounded), onPressed: _close),
          actions: [
            if (_zoomed)
              IconButton(
                tooltip: '원래 크기',
                icon: const Icon(Icons.zoom_out_map_rounded),
                onPressed: () => setState(() => _m = Matrix4.identity()),
              ),
            IconButton(
              tooltip: '방금 넣은 것 지우기',
              icon: const Icon(Icons.undo_rounded),
              onPressed: _items.isEmpty ? null : _undo,
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, List<Annotation>.of(_items)),
              child: const Text('완료', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
            ),
          ],
        ),
        body: Column(children: [
          Expanded(
            child: LayoutBuilder(builder: (context, box) {
              _viewport = Size(box.maxWidth, box.maxHeight);
              final r = _rect;
              return Listener(
                behavior: HitTestBehavior.opaque,
                onPointerDown: _down,
                onPointerMove: _move,
                onPointerUp: _up,
                onPointerCancel: _up,
                child: ClipRect(
                  child: Transform(
                    transform: _m,
                    child: SizedBox(
                      width: box.maxWidth,
                      height: box.maxHeight,
                      child: Stack(children: [
                        Positioned.fromRect(
                          rect: r,
                          child: Stack(fit: StackFit.expand, children: [
                            Image.memory(widget.image, fit: BoxFit.fill, gaplessPlayback: true),
                            CustomPaint(
                              painter: _AnnPainter(
                                items: List.of(_items),
                                cur: _cur == null ? null : List.of(_cur!),
                                curMode: _mode,
                                curColor: _mode == _Mode.highlighter ? _hlColors[_hlColor] : _penColors[_penColor],
                                curWidth: _mode == _Mode.highlighter ? _hlWidth : _penWidths[_penWidth],
                                textImgs: _textImgs,
                                turns: widget.turns,
                                flatW: widget.flatW,
                                viewW: _vw,
                              ),
                            ),
                          ]),
                        ),
                      ]),
                    ),
                  ),
                ),
              );
            }),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            child: Text(
              _mode == _Mode.text ? '글자를 넣을 곳을 누르세요 · 두 손가락으로 확대·이동' : '한 손가락으로 그리기 · 두 손가락으로 확대·이동',
              style: const TextStyle(color: Colors.white54, fontSize: 12),
            ),
          ),
          SafeArea(top: false, child: _toolbar()),
        ]),
      ),
    );
  }

  Widget _toolbar() {
    Widget modeBtn(_Mode m, IconData icon, String label) {
      final on = _mode == m;
      return Expanded(
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => setState(() => _mode = m),
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 8),
            decoration: BoxDecoration(
              color: on ? AppColors.accent.withValues(alpha: .25) : Colors.transparent,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: on ? AppColors.accent : Colors.white24),
            ),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, color: Colors.white, size: 22),
              const SizedBox(height: 2),
              Text(label, style: const TextStyle(color: Colors.white, fontSize: 12)),
            ]),
          ),
        ),
      );
    }

    final colors = _mode == _Mode.highlighter ? _hlColors : _penColors;
    final colorSel = _mode == _Mode.highlighter ? _hlColor : _penColor;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Row(children: [
          modeBtn(_Mode.pen, Icons.edit_rounded, '펜'),
          const SizedBox(width: 8),
          modeBtn(_Mode.highlighter, Icons.border_color_rounded, '형광펜'),
          const SizedBox(width: 8),
          modeBtn(_Mode.text, Icons.title_rounded, '글자'),
        ]),
        const SizedBox(height: 10),
        Row(children: [
          for (final (i, c) in colors.indexed)
            GestureDetector(
              onTap: () => setState(() => _mode == _Mode.highlighter ? _hlColor = i : _penColor = i),
              child: Container(
                width: 34,
                height: 34,
                margin: const EdgeInsets.only(right: 10),
                decoration: BoxDecoration(
                  color: Color(c),
                  shape: BoxShape.circle,
                  border: Border.all(color: colorSel == i ? AppColors.accent : Colors.white24, width: 3),
                ),
              ),
            ),
          const Spacer(),
          if (_mode == _Mode.pen)
            for (final (i, w) in _penWidths.indexed)
              GestureDetector(
                onTap: () => setState(() => _penWidth = i),
                child: Container(
                  width: 40,
                  height: 34,
                  margin: const EdgeInsets.only(left: 6),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: _penWidth == i ? AppColors.accent : Colors.white24, width: 2),
                  ),
                  alignment: Alignment.center,
                  child: Container(
                    width: 22,
                    height: 2 + w * 1500,
                    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(4)),
                  ),
                ),
              ),
        ]),
      ]),
    );
  }
}

class _AnnPainter extends CustomPainter {
  _AnnPainter({
    required this.items,
    required this.cur,
    required this.curMode,
    required this.curColor,
    required this.curWidth,
    required this.textImgs,
    required this.turns,
    required this.flatW,
    required this.viewW,
  });

  final List<Annotation> items;
  final List<(double, double)>? cur;
  final _Mode curMode;
  final int curColor;
  final double curWidth;
  final Map<Annotation, ui.Image> textImgs;
  final int turns, flatW, viewW;

  @override
  void paint(Canvas canvas, Size size) {
    final k = size.width / viewW; // 이미지 픽셀 → 화면
    void stroke(List<(double, double)> view, int color, double width, bool hl) {
      if (view.isEmpty) return;
      final paint = Paint()
        ..color = Color(color).withValues(alpha: hl ? 0.5 : 1)
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = math.max(1, width * flatW * k);
      Offset o((double, double) p) => Offset(p.$1 * size.width, p.$2 * size.height);
      if (view.length == 1) {
        canvas.drawCircle(o(view.first), paint.strokeWidth / 2, paint..style = PaintingStyle.fill);
        return;
      }
      final path = Path()..moveTo(o(view.first).dx, o(view.first).dy);
      for (final p in view.skip(1)) {
        path.lineTo(o(p).dx, o(p).dy);
      }
      canvas.drawPath(path, paint);
    }

    for (final a in items) {
      if (a.isText) {
        final img = textImgs[a];
        if (img == null) continue;
        final r = flatRectToView(a.rect!, turns);
        canvas.drawImageRect(
          img,
          Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
          Rect.fromLTWH(r.$1 * size.width, r.$2 * size.height, r.$3 * size.width, r.$4 * size.height),
          Paint()..filterQuality = FilterQuality.medium,
        );
      } else {
        stroke([for (final p in a.pts) flatToView(p, turns)], a.color, a.width, a.kind == kAnnHighlighter);
      }
    }
    if (cur != null) stroke(cur!, curColor, curWidth, curMode == _Mode.highlighter);
  }

  @override
  bool shouldRepaint(_AnnPainter old) => true;
}
