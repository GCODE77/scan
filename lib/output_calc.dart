// 인쇄·사진 워터마크·암호 입력의 순수 계산. Flutter·OpenCV에 기대지 않는다
// (tool_tests/output_test 에서 순수 Dart 로 시험한다).
import 'dart:math' as math;

/// PDF 워터마크와 같은 모양: 글자 크기는 페이지 너비의 12%, 반시계로 0.6라디안, 농도 18%, 진한 회색(0x424242).
const double kWmFontScale = 0.12;
const double kWmAngle = 0.6;
const double kWmOpacity = 0.18;
const int kWmGrey = 0x424242;

/// 글자가 너무 길어 페이지를 넘기면 페이지의 이 비율 안으로 줄인다 (사진 전용).
const double kWmMaxFill = 0.96;

/// 글자 그림을 그릴 때 기준 글꼴 크기(픽셀)와 그림 한 변의 상한.
const double kWmRefFont = 240;
const double kWmMaxSide = 3000;

/// 가로 [w], 세로 [h] 사각형을 [angle] 라디안 돌렸을 때 감싸는 상자 (너비, 높이).
(double, double) rotatedBox(double w, double h, double angle) {
  final c = math.cos(angle).abs(), s = math.sin(angle).abs();
  return (w * c + h * s, w * s + h * c);
}

/// 기준 크기 100에서 잰 글자 상자(너비 [textW100], 높이 [textH100])로 그림을 그릴 때 쓸 글꼴 크기.
/// 돌린 상자의 긴 변이 [kWmMaxSide]를 넘지 않게 [kWmRefFont]에서 줄인다.
double watermarkRefFont(double textW100, double textH100, {double angle = kWmAngle}) {
  final (rw, rh) = rotatedBox(textW100, textH100, angle);
  final longest = math.max(rw, rh);
  if (longest <= 0) return kWmRefFont;
  return math.min(kWmRefFont, 100 * kWmMaxSide / longest);
}

/// 사진 위 워터마크 위치: 페이지 대비 비율(왼쪽, 위, 너비, 높이). 합성은 stampPage 가 한다.
class WmStamp {
  const WmStamp(this.left, this.top, this.width, this.height);
  final double left, top, width, height;

  @override
  String toString() => 'WmStamp($left, $top, $width, $height)';
}

/// 투명 PNG(돌린 글자가 이미 그려진 [pngW]x[pngH]px, 글꼴 크기 [refFont]px)를
/// [pageW]x[pageH] 사진 가운데에 PDF 워터마크와 같은 크기로 놓는 자리.
/// 글자 크기 = 페이지 너비 x [kWmFontScale]. 페이지를 넘기면 [kWmMaxFill] 안으로 줄인다.
WmStamp? watermarkStamp({
  required int pageW,
  required int pageH,
  required int pngW,
  required int pngH,
  required double refFont,
}) {
  if (pageW <= 0 || pageH <= 0 || pngW <= 0 || pngH <= 0 || refFont <= 0) return null;
  var scale = kWmFontScale * pageW / refFont; // 그림 한 픽셀이 사진 몇 픽셀이 되나
  var w = pngW * scale / pageW, h = pngH * scale / pageH;
  final over = math.max(w, h) / kWmMaxFill;
  if (over > 1) {
    w /= over;
    h /= over;
  }
  return WmStamp((1 - w) / 2, (1 - h) / 2, w, h);
}

/// PDF·ZIP 암호로 쓸 수 있는 글자인지: 영문·숫자·기호(아스키 0x21~0x7E)만.
bool isValidPasswordChar(int codeUnit) => codeUnit >= 0x21 && codeUnit <= 0x7E;

bool isValidPassword(String s) => s.isNotEmpty && s.codeUnits.every(isValidPasswordChar);

/// 스위치가 켜져 있고 입력이 있을 때만 암호, 아니면 null (공백이 든 입력은 걸러내지 않고 그대로 거절).
String? normalizePassword(bool enabled, String input) {
  if (!enabled || input.isEmpty) return null;
  return isValidPassword(input) ? input : null;
}

/// 워터마크 글자: 스위치가 꺼져 있거나 비어 있으면 null.
String? normalizeWatermark(bool enabled, String input) {
  final t = input.trim();
  return enabled && t.isNotEmpty ? t : null;
}

/// 인쇄용 PDF 설정: 저장 시트의 A4·페이지 번호·워터마크·검색 가능을 따르고 암호만 뺀다.
class PrintSettings {
  const PrintSettings({
    required this.a4,
    required this.pageNumbers,
    required this.watermark,
    required this.searchable,
  });

  final bool a4, pageNumbers, searchable;
  final String? watermark;

  /// 인쇄용 PDF에는 암호를 걸지 않는다.
  String? get password => null;
}

PrintSettings toPrintSettings({
  required bool a4,
  required bool pageNumbers,
  required String? watermark,
  required bool searchable,
  String? password, // 받아도 쓰지 않는다
}) =>
    PrintSettings(a4: a4, pageNumbers: pageNumbers, watermark: watermark, searchable: searchable);

/// 파일 이름으로 쓸 수 없는 글자(\ / : * ? " < > | 와 제어 문자)를 '-' 로, 공백을 '_' 로 바꾸고
/// 앞뒤의 점·공백을 걷어 낸다. 비면 [fallback]. 너무 길면 100자로 자른다.
String safeFileName(String raw, {String fallback = '문서'}) {
  var s = raw.replaceAll(RegExp(r'\s+'), '_').replaceAll(RegExp(r'[\x5c/:*?"<>|\x00-\x1f]'), '-');
  s = s.replaceAll(RegExp(r'^[.\s_]+|[.\s]+$'), '');
  if (s.length > 100) s = s.substring(0, 100);
  return s.isEmpty ? fallback : s;
}

/// 저장·공유 중 난 예외를 사람이 읽는 한국어 안내로 바꾼다 (원문은 화면에 내지 않는다).
String friendlyIoMessage(Object e, {String action = '저장'}) {
  final t = '${e.runtimeType} $e'.toLowerCase();
  if (t.contains('no space') || t.contains('enospc') || t.contains('space left')) {
    return '저장 공간이 부족해서 $action하지 못했어요. 공간을 비우고 다시 시도해 주세요.';
  }
  if (t.contains('permission') || t.contains('denied') || t.contains('access')) {
    return '권한이 없어서 $action하지 못했어요. 설정에서 사진·파일 권한을 확인해 주세요.';
  }
  if (t.contains('outofmemory') || t.contains('out of memory')) {
    return '메모리가 부족해서 $action하지 못했어요. 페이지 수나 화질을 줄여 보세요.';
  }
  if (t.contains('filesystem') || t.contains('path') || t.contains('invalid')) {
    return '파일을 만들지 못했어요. 파일 이름에 특이한 글자가 있는지 확인해 주세요.';
  }
  return '$action하지 못했어요. 다시 시도해 주세요.';
}
