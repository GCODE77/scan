import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'edit_calc.dart';
import 'theme.dart';

/// 수동 회전 결과. [angle]은 화면에서 시계 방향이 양수인 각도(도), [turnsDelta]는 90도 돌린 횟수(오른쪽 +).
class RotateResult {
  const RotateResult(this.angle, this.turnsDelta);
  final double angle;
  final int turnsDelta;
}

/// 수동 회전: 미리보기 위 격자를 보며 슬라이더(-45~45도, 0.1도 단위)와 90도 버튼으로 돌린다.
/// [image]는 편 이미지(필터 전), [turns]는 지금 페이지의 90도 회전 수. 취소하면 null.
class RotateScreen extends StatefulWidget {
  const RotateScreen({super.key, required this.image, this.turns = 0});

  final Uint8List image;
  final int turns;

  @override
  State<RotateScreen> createState() => _RotateScreenState();
}

class _RotateScreenState extends State<RotateScreen> {
  double _angle = 0; // 시계 방향 +
  int _delta = 0;
  Size? _px;

  @override
  void initState() {
    super.initState();
    decodeImageFromList(widget.image).then((img) {
      if (mounted) setState(() => _px = Size(img.width.toDouble(), img.height.toDouble()));
    });
  }

  void _set(double v) => setState(() => _angle = normalizeRotation(v));

  void _quarter(int dir) {
    HapticFeedback.selectionClick();
    setState(() => _delta += dir);
  }

  bool get _changed => _angle != 0 || normalizeQuarter(_delta) != 0;

  @override
  Widget build(BuildContext context) {
    final px = _px;
    final turns = widget.turns + _delta;
    final sideways = normalizeQuarter(turns) % 2 == 1;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('수동 회전'),
          Text('격자에 글줄이나 가장자리를 맞춰 보세요. 모서리는 주변 색으로 채워져요',
              style: TextStyle(fontSize: 12, color: Colors.white.withValues(alpha: .6))),
        ]),
      ),
      body: Column(children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: px == null
                ? const Center(child: CircularProgressIndicator())
                : LayoutBuilder(builder: (context, box) {
                    final vw = sideways ? px.height : px.width, vh = sideways ? px.width : px.height;
                    final s = math.min(box.maxWidth / vw, box.maxHeight / vh);
                    final w = vw * s, h = vh * s;
                    return Center(
                      child: SizedBox(
                        width: w,
                        height: h,
                        child: ClipRect(
                          child: Stack(fit: StackFit.expand, children: [
                            Transform.rotate(
                              angle: _angle * math.pi / 180,
                              child: RotatedBox(
                                quarterTurns: normalizeQuarter(turns),
                                child: Image.memory(widget.image,
                                    fit: BoxFit.fill, cacheWidth: 1600, gaplessPlayback: true),
                              ),
                            ),
                            const IgnorePointer(child: CustomPaint(painter: _GridPainter())),
                          ]),
                        ),
                      ),
                    );
                  }),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 0),
          child: Row(children: [
            IconButton(
              tooltip: '0.1도 왼쪽',
              icon: const Icon(Icons.remove_circle_outline, color: Colors.white),
              onPressed: _angle <= -kRotateMax ? null : () => _set(_angle - 0.1),
            ),
            Expanded(
              child: Slider(
                value: _angle,
                min: -kRotateMax,
                max: kRotateMax,
                divisions: (kRotateMax * 2 * 10).round(),
                onChanged: _set,
              ),
            ),
            IconButton(
              tooltip: '0.1도 오른쪽',
              icon: const Icon(Icons.add_circle_outline, color: Colors.white),
              onPressed: _angle >= kRotateMax ? null : () => _set(_angle + 0.1),
            ),
            SizedBox(
              width: 64,
              child: Text(
                  '${_angle > 0 ? '+' : ''}${_angle.toStringAsFixed(1)}°',
                  textAlign: TextAlign.right,
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
            ),
          ]),
        ),
        const Padding(
          padding: EdgeInsets.only(bottom: 4),
          child: Text('왼쪽으로 밀면 반시계, 오른쪽으로 밀면 시계 방향', style: TextStyle(color: Colors.white54, fontSize: 12)),
        ),
        SizedBox(
          height: 48,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            children: [
              _chip(Icons.rotate_left, '왼쪽 90도', () => _quarter(-1)),
              _chip(Icons.rotate_right, '오른쪽 90도', () => _quarter(1)),
              _chip(Icons.restart_alt_rounded, '0으로', () {
                HapticFeedback.selectionClick();
                setState(() {
                  _angle = 0;
                  _delta = 0;
                });
              }),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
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
                  onPressed: px == null || !_changed
                      ? null
                      : () => Navigator.pop(context, RotateResult(_angle, normalizeQuarter(_delta) == 0 ? 0 : _delta)),
                  icon: const Icon(Icons.check_rounded),
                  label: const Text('적용'),
                ),
              ),
            ),
          ]),
        ),
      ]),
    );
  }

  Widget _chip(IconData icon, String label, VoidCallback onTap) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: ActionChip(avatar: Icon(icon, size: 18), label: Text(label), onPressed: onTap),
      );
}

/// 미리보기 위 격자 (가로·세로 8칸, 가운데 선은 진하게)
class _GridPainter extends CustomPainter {
  const _GridPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final thin = Paint()
      ..color = Colors.white30
      ..strokeWidth = 1;
    final mid = Paint()
      ..color = AppColors.accent.withValues(alpha: .8)
      ..strokeWidth = 1.5;
    for (var i = 1; i < 8; i++) {
      final p = i == 4 ? mid : thin;
      canvas.drawLine(Offset(size.width * i / 8, 0), Offset(size.width * i / 8, size.height), p);
      canvas.drawLine(Offset(0, size.height * i / 8), Offset(size.width, size.height * i / 8), p);
    }
  }

  @override
  bool shouldRepaint(_GridPainter old) => false;
}
