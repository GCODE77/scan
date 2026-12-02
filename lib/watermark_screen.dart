import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'edit_calc.dart';
import 'output_calc.dart';
import 'theme.dart';
import 'watermark_render.dart';

/// 워터마크 넣기에서 고른 값. 위치는 페이지 안 가운데 점(0~1), 크기는 페이지 너비에 대한 비율.
class WatermarkChoice {
  const WatermarkChoice({
    required this.text,
    required this.color,
    required this.opacity,
    required this.angle,
    required this.widthFrac,
    required this.cx,
    required this.cy,
    required this.allPages,
  });

  final String text;
  final int color;
  final double opacity;

  /// 라디안 (양수는 오른쪽 위로 올라감)
  final double angle;
  final double widthFrac, cx, cy;
  final bool allPages;
}

const _colors = <(String, int)>[
  ('회색', kWmGrey),
  ('검정', 0x000000),
  ('빨강', 0xC62828),
  ('파랑', 0x1A3FB5),
  ('흰색', 0xFFFFFF),
];

const _angles = <(String, double)>[
  ('비스듬히', kWmAngle),
  ('가로', 0),
  ('반대로 비스듬히', -kWmAngle),
  ('세로', math.pi / 2),
];

/// 워터마크 넣기: 글자·크기·투명도·위치를 정하면서 미리보기로 본다. 취소하면 null.
/// [image]는 지금 페이지 이미지(미리보기), [pageCount]가 2 이상이면 모든 페이지에 넣기를 고를 수 있다.
class WatermarkScreen extends StatefulWidget {
  const WatermarkScreen({super.key, required this.image, required this.pageCount, this.initialText = ''});

  final Uint8List image;
  final int pageCount;
  final String initialText;

  @override
  State<WatermarkScreen> createState() => _WatermarkScreenState();
}

class _WatermarkScreenState extends State<WatermarkScreen> {
  late final _text = TextEditingController(text: widget.initialText);
  double _opacity = 0.3;
  double _size = 0.6;
  int _colorIdx = 0;
  int _angleIdx = 0;
  Offset _center = const Offset(0.5, 0.5);
  bool _all = false;

  WatermarkPng? _png; // 불투명으로 그린 미리보기 그림 (투명도는 화면에서 입힌다)
  Timer? _debounce;
  bool _rendering = false;
  bool _failed = false;
  Size? _px;

  @override
  void initState() {
    super.initState();
    decodeImageFromList(widget.image).then((img) {
      if (mounted) setState(() => _px = Size(img.width.toDouble(), img.height.toDouble()));
    });
    _render();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _text.dispose();
    super.dispose();
  }

  void _later() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), _render);
  }

  Future<void> _render() async {
    if (_rendering) {
      _later();
      return;
    }
    _rendering = true;
    try {
      final png = await renderWatermarkPng(_text.text.trim(),
          color: _colors[_colorIdx].$2, opacity: 1, angle: _angles[_angleIdx].$2);
      if (mounted) {
        setState(() {
          _png = png;
          _failed = false;
        });
      }
    } catch (e) {
      debugPrint('워터마크 미리보기 실패: $e');
      if (mounted) setState(() => _failed = true);
    } finally {
      _rendering = false;
    }
  }

  void _done() {
    final t = _text.text.trim();
    if (t.isEmpty) return;
    Navigator.pop(
        context,
        WatermarkChoice(
          text: t,
          color: _colors[_colorIdx].$2,
          opacity: _opacity,
          angle: _angles[_angleIdx].$2,
          widthFrac: _size,
          cx: _center.dx,
          cy: _center.dy,
          allPages: _all,
        ));
  }

  @override
  Widget build(BuildContext context) {
    final px = _px;
    final empty = _text.text.trim().isEmpty;
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        backgroundColor: AppColors.bg,
        foregroundColor: Colors.white,
        title: const Text('워터마크 넣기'),
      ),
      body: Column(children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: px == null
                ? const Center(child: CircularProgressIndicator())
                : LayoutBuilder(builder: (context, box) {
                    final s = math.min(box.maxWidth / px.width, box.maxHeight / px.height);
                    final w = px.width * s, h = px.height * s;
                    final png = _png;
                    Widget? mark;
                    if (png != null && !empty) {
                      final r = watermarkPlacement(
                          pageW: px.width,
                          pageH: px.height,
                          pngW: png.width.toDouble(),
                          pngH: png.height.toDouble(),
                          widthFrac: _size,
                          cx: _center.dx,
                          cy: _center.dy);
                      mark = Positioned(
                        left: r.left * w,
                        top: r.top * h,
                        width: r.width * w,
                        height: r.height * h,
                        child: IgnorePointer(
                          child: Opacity(opacity: _opacity, child: Image.memory(png.png, fit: BoxFit.fill)),
                        ),
                      );
                    }
                    return Center(
                      child: GestureDetector(
                        // 끌어서 위치 옮기기
                        onPanUpdate: (e) => setState(() => _center = Offset(
                            (_center.dx + e.delta.dx / w).clamp(0.0, 1.0),
                            (_center.dy + e.delta.dy / h).clamp(0.0, 1.0))),
                        child: SizedBox(
                          width: w,
                          height: h,
                          child: ClipRect(
                            child: Stack(children: [
                              Positioned.fill(
                                  child: Image.memory(widget.image, fit: BoxFit.fill, gaplessPlayback: true)),
                              ?mark,
                            ]),
                          ),
                        ),
                      ),
                    );
                  }),
          ),
        ),
        const Padding(
          padding: EdgeInsets.only(bottom: 4),
          child: Text('글자를 끌어서 위치를 옮길 수 있어요', style: TextStyle(color: Colors.white54, fontSize: 12)),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
          child: TextField(
            controller: _text,
            maxLength: 40,
            style: const TextStyle(color: Colors.white),
            decoration: InputDecoration(
              isDense: true,
              counterText: '',
              hintText: '워터마크 글자 (예: 사본, 대외비)',
              errorText: _failed ? '글자를 그리지 못했어요. 다른 글자로 바꿔 보세요' : null,
              suffixIcon: IconButton(
                tooltip: '가운데로',
                icon: const Icon(Icons.filter_center_focus_rounded),
                onPressed: () => setState(() => _center = const Offset(0.5, 0.5)),
              ),
            ),
            onChanged: (_) {
              setState(() {});
              _later();
            },
          ),
        ),
        _slider('크기', _size, 0.1, 1.0, (v) => setState(() => _size = v), '${(_size * 100).round()}%'),
        _slider('투명도', _opacity, 0.05, 1.0, (v) => setState(() => _opacity = v), '${(_opacity * 100).round()}%'),
        SizedBox(
          height: 44,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            children: [
              for (final (i, (label, _)) in _angles.indexed)
                _choice(label, _angleIdx == i, () {
                  setState(() => _angleIdx = i);
                  _later();
                }),
              const SizedBox(width: 10),
              for (final (i, (label, c)) in _colors.indexed)
                _choice(label, _colorIdx == i, () {
                  setState(() => _colorIdx = i);
                  _later();
                }, dot: Color(c | 0xFF000000)),
            ],
          ),
        ),
        if (widget.pageCount > 1)
          SwitchListTile(
            dense: true,
            title: Text('모든 페이지(${widget.pageCount}장)에 넣기', style: const TextStyle(color: Colors.white)),
            value: _all,
            onChanged: (v) => setState(() => _all = v),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
          child: Row(children: [
            Expanded(
              child: SizedBox(
                height: 52,
                child: OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('취소')),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: SizedBox(
                height: 52,
                child: FilledButton.icon(
                  onPressed: empty || _png == null ? null : _done,
                  icon: const Icon(Icons.check_rounded),
                  label: const Text('넣기'),
                ),
              ),
            ),
          ]),
        ),
      ]),
    );
  }

  Widget _slider(String label, double v, double min, double max, ValueChanged<double> on, String shown) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 16, 0),
        child: Row(children: [
          SizedBox(width: 52, child: Text(label, style: const TextStyle(color: Colors.white70, fontSize: 12))),
          Expanded(child: Slider(value: v, min: min, max: max, onChanged: on)),
          SizedBox(
              width: 44,
              child: Text(shown,
                  textAlign: TextAlign.right, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700))),
        ]),
      );

  Widget _choice(String label, bool on, VoidCallback tap, {Color? dot}) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: ChoiceChip(
          avatar: dot == null ? null : CircleAvatar(backgroundColor: dot, radius: 7),
          label: Text(label),
          selected: on,
          onSelected: (_) {
            HapticFeedback.selectionClick();
            tap();
          },
        ),
      );
}
