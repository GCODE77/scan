import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'erase_ops.dart';
import 'theme.dart';

/// 지우개 화면을 열고, 지운 결과(JPG)를 돌려준다. 취소하거나 바뀐 게 없으면 null.
/// 지울 곳을 붓으로 칠하거나, 눌러서 비슷한 색 영역을 고르거나(자석), 사각형으로 끌어 고른 뒤 '지우기'를 누르면
/// 주변 색으로 메운다.
Future<Uint8List?> openEraseScreen(BuildContext context, Uint8List image) {
  return Navigator.of(context).push<Uint8List>(
    MaterialPageRoute(fullscreenDialog: true, builder: (_) => _EraseScreen(image: image)),
  );
}

enum _Tool { brush, magnet, rect }

/// 되돌리기용 한 칸: 이미지와 선택 영역
class _Snap {
  _Snap(this.jpg, this.mask);
  final Uint8List jpg;
  final Uint8List mask; // 수정할 때마다 새로 만들므로 참조만 들고 있어도 안전하다
}

class _EraseScreen extends StatefulWidget {
  const _EraseScreen({required this.image});
  final Uint8List image;

  @override
  State<_EraseScreen> createState() => _EraseScreenState();
}

class _EraseScreenState extends State<_EraseScreen> {
  late Uint8List _cur = widget.image;
  ui.Image? _img; // 화면에 그릴 현재 이미지
  ui.Image? _overlay; // 선택 영역(반투명 빨강), 격자 크기
  int _overlaySeq = 0;
  int _iw = 0, _ih = 0, _gw = 0, _gh = 0;
  Uint8List _mask = Uint8List(0);

  final List<_Snap> _undo = [];
  final List<_Snap> _redo = [];
  bool _changed = false; // 지우기를 한 번이라도 적용했는가
  bool _busy = false;
  String _busyText = '';

  _Tool _tool = _Tool.brush;
  double _brushDp = 36;
  double _tol = 25;

  // 보기 변환: 화면 = 중심 + _off + (이미지점 - 이미지중심) * s,  s = 맞춤배율 * _zoom
  double _zoom = 1;
  Offset _off = Offset.zero;
  Size _box = Size.zero;

  // 손가락 추적
  final Map<int, Offset> _ptrs = {};
  bool _multi = false; // 두 손가락을 댄 적이 있는 동안은 칠하지 않는다
  Offset _down = Offset.zero;
  bool _moved = false;
  List<Offset> _live = []; // 칠하는 중인 선 (화면 좌표)
  Offset? _rectA, _rectB; // 사각형 끄는 중 (화면 좌표)
  double _baseDist = 1, _baseZoom = 1;
  Offset _baseMid = Offset.zero, _baseOff = Offset.zero;

  @override
  void initState() {
    super.initState();
    _loadImage(first: true);
  }

  @override
  void dispose() {
    _img?.dispose();
    _overlay?.dispose();
    super.dispose();
  }

  Future<void> _loadImage({bool first = false}) async {
    try {
      final codec = await ui.instantiateImageCodec(_cur);
      final frame = await codec.getNextFrame();
      codec.dispose();
      if (!mounted) {
        frame.image.dispose();
        return;
      }
      final old = _img;
      setState(() {
        _img = frame.image;
        if (first) {
          _iw = frame.image.width;
          _ih = frame.image.height;
          final g = maskGrid(_iw, _ih);
          _gw = g.$1;
          _gh = g.$2;
          _mask = Uint8List(_gw * _gh);
        }
      });
      old?.dispose();
    } catch (_) {
      if (mounted) {
        _toast('사진을 열지 못했어요');
        Navigator.of(context).pop();
      }
    }
  }

  void _toast(String t) {
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(t), duration: const Duration(seconds: 2)));
  }

  // ------------------------------------------------------------ 좌표

  double get _fit => (_iw == 0 || _box.isEmpty) ? 1 : math.min(_box.width / _iw, _box.height / _ih);
  double get _s => _fit * _zoom;
  Offset get _center => Offset(_box.width / 2, _box.height / 2);

  /// 이미지 왼쪽 위가 놓인 화면 위치
  Offset get _origin => _center + _off - Offset(_iw * _s / 2, _ih * _s / 2);

  Offset _toImage(Offset p) => (p - _origin) / _s;
  Offset _toGrid(Offset p) {
    final i = _toImage(p);
    return Offset(i.dx * _gw / _iw, i.dy * _gh / _ih);
  }

  Offset _clampOff(Offset o, double s) {
    final mx = _iw * s / 2 + _box.width / 2 - 48;
    final my = _ih * s / 2 + _box.height / 2 - 48;
    return Offset(o.dx.clamp(-mx, mx), o.dy.clamp(-my, my));
  }

  // ------------------------------------------------------------ 손가락 입력

  void _onDown(PointerDownEvent e) {
    if (_busy || _img == null) return;
    _ptrs[e.pointer] = e.localPosition;
    if (_ptrs.length == 1) {
      _multi = false;
      _moved = false;
      _down = e.localPosition;
      _baseOff = _off;
      if (_tool == _Tool.brush) {
        setState(() => _live = [e.localPosition]);
      } else if (_tool == _Tool.rect) {
        setState(() {
          _rectA = e.localPosition;
          _rectB = e.localPosition;
        });
      }
    } else if (_ptrs.length == 2) {
      _multi = true;
      setState(() {
        _live = [];
        _rectA = _rectB = null;
      });
      _rebase();
    }
  }

  void _rebase() {
    final ps = _ptrs.values.toList();
    _baseDist = math.max(1, (ps[0] - ps[1]).distance);
    _baseMid = (ps[0] + ps[1]) / 2;
    _baseZoom = _zoom;
    _baseOff = _off;
  }

  void _onMove(PointerMoveEvent e) {
    if (!_ptrs.containsKey(e.pointer)) return;
    _ptrs[e.pointer] = e.localPosition;
    if (_ptrs.length >= 2) {
      final ps = _ptrs.values.toList();
      final dist = math.max(1.0, (ps[0] - ps[1]).distance);
      final mid = (ps[0] + ps[1]) / 2;
      final z1 = (_baseZoom * dist / _baseDist).clamp(1.0, 16.0);
      final ratio = z1 / _baseZoom;
      final off1 = (mid - _center) - (_baseMid - _center - _baseOff) * ratio;
      setState(() {
        _zoom = z1;
        _off = _clampOff(off1, _fit * z1);
      });
      return;
    }
    if (_multi) return;
    final p = e.localPosition;
    switch (_tool) {
      case _Tool.brush:
        setState(() => _live = [..._live, p]);
      case _Tool.rect:
        setState(() => _rectB = p);
      case _Tool.magnet:
        if (!_moved && (p - _down).distance > 10) _moved = true;
        if (_moved) setState(() => _off = _clampOff(_baseOff + (p - _down), _s));
    }
  }

  void _onUp(PointerUpEvent e) {
    final was = _ptrs.length;
    _ptrs.remove(e.pointer);
    if (was >= 2) {
      if (_ptrs.length >= 2) _rebase();
      return;
    }
    if (_multi) {
      if (_ptrs.isEmpty) _multi = false;
      return;
    }
    if (_busy) return;
    switch (_tool) {
      case _Tool.brush:
        _commitStroke();
      case _Tool.rect:
        _commitRect();
      case _Tool.magnet:
        if (!_moved) _magnetAt(e.localPosition);
    }
  }

  void _onCancel(PointerCancelEvent e) {
    _ptrs.remove(e.pointer);
    setState(() {
      _live = [];
      _rectA = _rectB = null;
    });
  }

  // ------------------------------------------------------------ 선택 만들기

  void _pushUndo() {
    _undo.add(_Snap(_cur, _mask));
    if (_undo.length > 25) _undo.removeAt(0);
    _redo.clear();
  }

  void _setMask(Uint8List m) {
    setState(() => _mask = m);
    _rebuildOverlay();
  }

  void _commitStroke() {
    final pts = _live;
    setState(() => _live = []);
    if (pts.isEmpty) return;
    final radius = math.max(1.0, (_brushDp / 2) / (_s * _iw / _gw));
    final m = Uint8List.fromList(_mask);
    maskStroke(m, _gw, _gh, [for (final p in pts) (_toGrid(p).dx, _toGrid(p).dy)], radius);
    _pushUndo();
    _setMask(m);
  }

  void _commitRect() {
    final a = _rectA, b = _rectB;
    setState(() => _rectA = _rectB = null);
    if (a == null || b == null) return;
    if ((a - b).distance < 6) return; // 그냥 누른 것
    final ga = _toGrid(a), gb = _toGrid(b);
    final m = Uint8List.fromList(_mask);
    maskRect(m, _gw, _gh, ga.dx, ga.dy, gb.dx, gb.dy);
    _pushUndo();
    _setMask(m);
  }

  Future<void> _magnetAt(Offset p) async {
    final i = _toImage(p);
    if (i.dx < 0 || i.dy < 0 || i.dx >= _iw || i.dy >= _ih) return;
    setState(() {
      _busy = true;
      _busyText = '비슷한 곳을 찾는 중...';
    });
    try {
      final sel = await magnetSelect(_cur, i.dx / _iw, i.dy / _ih, _tol.round());
      if (!mounted) return;
      final m = Uint8List.fromList(_mask);
      maskUnion(m, sel);
      _pushUndo();
      _setMask(m);
      if (maskCount(sel) > _gw * _gh * 0.6) {
        _toast('넓은 곳이 골라졌어요. 허용 범위를 줄여 보세요');
      }
    } catch (_) {
      if (mounted) _toast('선택하지 못했어요. 다시 눌러 보세요');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _rebuildOverlay() async {
    final seq = ++_overlaySeq;
    if (maskCount(_mask) == 0) {
      final old = _overlay;
      setState(() => _overlay = null);
      old?.dispose();
      return;
    }
    final px = Uint8List(_gw * _gh * 4);
    for (var i = 0; i < _mask.length; i++) {
      if (_mask[i] != 0) {
        px[i * 4] = 255;
        px[i * 4 + 1] = 40;
        px[i * 4 + 2] = 40;
        px[i * 4 + 3] = 255;
      }
    }
    ui.decodeImageFromPixels(px, _gw, _gh, ui.PixelFormat.rgba8888, (img) {
      if (!mounted || seq != _overlaySeq) {
        img.dispose();
        return;
      }
      final old = _overlay;
      setState(() => _overlay = img);
      old?.dispose();
    });
  }

  // ------------------------------------------------------------ 지우기·되돌리기

  Future<bool> _applyErase() async {
    if (maskCount(_mask) == 0) return true;
    setState(() {
      _busy = true;
      _busyText = '지우는 중...';
    });
    try {
      final out = await eraseMasked(_cur, _mask, _gw, _gh);
      if (!mounted) return false;
      _undo.add(_Snap(_cur, _mask));
      if (_undo.length > 25) _undo.removeAt(0);
      _redo.clear();
      _cur = out;
      _changed = true;
      _mask = Uint8List(_gw * _gh);
      await _loadImage();
      _rebuildOverlay();
      HapticFeedback.lightImpact();
      return true;
    } catch (_) {
      if (mounted) _toast('지우지 못했어요. 다시 시도해 주세요');
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _undoStep() async {
    if (_undo.isEmpty || _busy) return;
    final s = _undo.removeLast();
    _redo.add(_Snap(_cur, _mask));
    await _restore(s);
  }

  Future<void> _redoStep() async {
    if (_redo.isEmpty || _busy) return;
    final s = _redo.removeLast();
    _undo.add(_Snap(_cur, _mask));
    await _restore(s);
  }

  Future<void> _restore(_Snap s) async {
    final imgChanged = !identical(s.jpg, _cur);
    _cur = s.jpg;
    _mask = s.mask;
    _changed = !identical(_cur, widget.image);
    if (imgChanged) await _loadImage();
    _rebuildOverlay();
    if (mounted) setState(() {});
  }

  void _clearSelection() {
    if (maskCount(_mask) == 0) return;
    _pushUndo();
    _setMask(Uint8List(_gw * _gh));
  }

  // ------------------------------------------------------------ 끝내기

  bool get _hasPending => maskCount(_mask) > 0;
  bool get _dirty => _changed || _hasPending;

  Future<void> _done() async {
    if (_busy) return;
    if (_hasPending && !await _applyErase()) return;
    if (!mounted) return;
    Navigator.of(context).pop(_changed ? _cur : null);
  }

  Future<void> _cancel() async {
    if (_busy) return;
    if (!_dirty) {
      Navigator.of(context).pop();
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('지운 내용을 버릴까요?'),
        content: const Text('나가면 지금까지 지운 내용이 사라져요.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('계속 편집')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('버리고 나가기')),
        ],
      ),
    );
    if (ok == true && mounted) Navigator.of(context).pop();
  }

  // ------------------------------------------------------------ 화면

  String get _hint => switch (_tool) {
        _Tool.brush => '지울 곳을 손가락으로 칠하세요. 두 손가락으로 확대·이동',
        _Tool.magnet => '지울 곳을 눌러 보세요. 비슷한 색이 한 번에 골라져요',
        _Tool.rect => '지울 곳을 사각형으로 끌어 고르세요',
      };

  @override
  Widget build(BuildContext context) {
    final pending = _hasPending;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _cancel();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(icon: const Icon(Icons.close), tooltip: '취소', onPressed: _cancel),
          title: const Text('지우개'),
          actions: [
            IconButton(
              icon: const Icon(Icons.undo),
              tooltip: '되돌리기',
              onPressed: _undo.isEmpty || _busy ? null : _undoStep,
            ),
            IconButton(
              icon: const Icon(Icons.redo),
              tooltip: '다시하기',
              onPressed: _redo.isEmpty || _busy ? null : _redoStep,
            ),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: TextButton(
                onPressed: _busy || !_dirty ? null : _done,
                child: const Text('완료', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
              ),
            ),
          ],
        ),
        body: Column(
          children: [
            Expanded(
              child: LayoutBuilder(builder: (context, c) {
                _box = Size(c.maxWidth, c.maxHeight);
                return Stack(
                  children: [
                    Positioned.fill(
                      child: ClipRect(
                        child: Listener(
                          behavior: HitTestBehavior.opaque,
                          onPointerDown: _onDown,
                          onPointerMove: _onMove,
                          onPointerUp: _onUp,
                          onPointerCancel: _onCancel,
                          child: _img == null
                              ? const Center(child: CircularProgressIndicator())
                              : CustomPaint(
                                  painter: _EditPainter(
                                    image: _img!,
                                    overlay: _overlay,
                                    origin: _origin,
                                    s: _s,
                                    gw: _gw,
                                    gh: _gh,
                                    live: _live,
                                    brushDp: _brushDp,
                                    rectA: _rectA,
                                    rectB: _rectB,
                                  ),
                                  size: Size.infinite,
                                ),
                        ),
                      ),
                    ),
                    Positioned(
                      left: 12,
                      right: 12,
                      top: 8,
                      child: IgnorePointer(
                        child: Center(
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                            decoration: BoxDecoration(
                                color: Colors.black54, borderRadius: BorderRadius.circular(20)),
                            child: Text(_hint, style: const TextStyle(fontSize: 13, color: Colors.white70)),
                          ),
                        ),
                      ),
                    ),
                    if (_zoom > 1.01)
                      Positioned(
                        right: 10,
                        bottom: 10,
                        child: FilledButton.tonal(
                          style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
                          onPressed: () => setState(() {
                            _zoom = 1;
                            _off = Offset.zero;
                          }),
                          child: const Text('전체 보기'),
                        ),
                      ),
                    if (_busy)
                      Positioned.fill(
                        child: ColoredBox(
                          color: Colors.black45,
                          child: Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const CircularProgressIndicator(),
                                const SizedBox(height: 12),
                                Text(_busyText, style: const TextStyle(fontSize: 15)),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                );
              }),
            ),
            Container(
              color: AppColors.surface,
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(children: [
                        _toolButton(_Tool.brush, Icons.brush, '붓으로 칠하기'),
                        const SizedBox(width: 8),
                        _toolButton(_Tool.magnet, Icons.auto_fix_high, '자석'),
                        const SizedBox(width: 8),
                        _toolButton(_Tool.rect, Icons.crop_square, '사각형'),
                      ]),
                      if (_tool != _Tool.rect)
                        Row(children: [
                          Text(_tool == _Tool.brush ? '굵기' : '허용 범위',
                              style: const TextStyle(color: AppColors.muted, fontSize: 13)),
                          Expanded(
                            child: Slider(
                              min: _tool == _Tool.brush ? 12 : 3,
                              max: _tool == _Tool.brush ? 96 : 80,
                              value: _tool == _Tool.brush ? _brushDp : _tol,
                              onChanged: (v) => setState(() {
                                if (_tool == _Tool.brush) {
                                  _brushDp = v;
                                } else {
                                  _tol = v;
                                }
                              }),
                            ),
                          ),
                          SizedBox(
                            width: 64,
                            child: Text(
                              _tool == _Tool.brush ? '${_brushDp.round()}' : '${_tol.round()}',
                              textAlign: TextAlign.end,
                              style: const TextStyle(color: AppColors.muted, fontSize: 13),
                            ),
                          ),
                        ])
                      else
                        const SizedBox(height: 8),
                      Row(children: [
                        OutlinedButton(
                          style: OutlinedButton.styleFrom(minimumSize: const Size(0, 54)),
                          onPressed: pending && !_busy ? _clearSelection : null,
                          child: const Text('선택 해제'),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: pending && !_busy ? _applyErase : null,
                            icon: const Icon(Icons.cleaning_services_outlined),
                            label: const Text('지우기'),
                          ),
                        ),
                      ]),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _toolButton(_Tool t, IconData icon, String label) {
    final on = _tool == t;
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => setState(() {
          _tool = t;
          _live = [];
          _rectA = _rectB = null;
        }),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: on ? AppColors.accent.withValues(alpha: .18) : AppColors.card,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: on ? AppColors.accent : Colors.transparent, width: 1.5),
          ),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, color: on ? AppColors.accent : Colors.white70),
            const SizedBox(height: 2),
            Text(label,
                style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                    color: on ? AppColors.accent : Colors.white70)),
          ]),
        ),
      ),
    );
  }
}

class _EditPainter extends CustomPainter {
  _EditPainter({
    required this.image,
    required this.overlay,
    required this.origin,
    required this.s,
    required this.gw,
    required this.gh,
    required this.live,
    required this.brushDp,
    required this.rectA,
    required this.rectB,
  });

  final ui.Image image;
  final ui.Image? overlay;
  final Offset origin;
  final double s;
  final int gw, gh;
  final List<Offset> live;
  final double brushDp;
  final Offset? rectA, rectB;

  @override
  void paint(Canvas canvas, Size size) {
    final dst = Rect.fromLTWH(origin.dx, origin.dy, image.width * s, image.height * s);
    canvas.drawImageRect(
        image, Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()), dst,
        Paint()..filterQuality = FilterQuality.medium);

    // 선택 영역: 겹쳐 칠해도 진해지지 않게 한 겹으로 그린 뒤 반투명으로 얹는다
    canvas.saveLayer(Offset.zero & size, Paint()..color = const Color.fromRGBO(255, 255, 255, 0.47));
    if (overlay != null) {
      canvas.drawImageRect(overlay!, Rect.fromLTWH(0, 0, gw.toDouble(), gh.toDouble()), dst, Paint());
    }
    const red = Color(0xFFFF2828);
    if (live.isNotEmpty) {
      final p = Paint()
        ..color = red
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = brushDp;
      if (live.length == 1) {
        canvas.drawCircle(live.first, brushDp / 2, Paint()..color = red);
      } else {
        final path = Path()..moveTo(live.first.dx, live.first.dy);
        for (final q in live.skip(1)) {
          path.lineTo(q.dx, q.dy);
        }
        canvas.drawPath(path, p);
      }
    }
    if (rectA != null && rectB != null) {
      canvas.drawRect(Rect.fromPoints(rectA!, rectB!), Paint()..color = red);
    }
    canvas.restore();
    if (rectA != null && rectB != null) {
      canvas.drawRect(
          Rect.fromPoints(rectA!, rectB!),
          Paint()
            ..color = Colors.white
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5);
    }
  }

  @override
  bool shouldRepaint(_EditPainter o) => true;
}
