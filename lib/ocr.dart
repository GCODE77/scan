import 'dart:io';
import 'dart:ui' show Rect;

import 'package:flutter/foundation.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:path_provider/path_provider.dart';

import 'annotation_geom.dart';
import 'ocr_modules.dart';
import 'scanner.dart';
import 'signature.dart';

/// 인식된 한 줄: 글자와 페이지 이미지 안의 위치(픽셀).
class OcrLine {
  OcrLine(this.text, this.box);

  final String text;
  final Rect box;
}

/// 한 페이지의 OCR 결과.
class OcrResult {
  OcrResult(this.lines);

  final List<OcrLine> lines;

  String get text => lines.map((l) => l.text).join('\n');
}

/// 스캔된 페이지 한 장.
/// [flat]은 편 원본, [jpg]는 필터·회전을 입힌 최종 결과.
class ScanPage {
  ScanPage({required this.det, required this.shape, required this.part, required this.flat, String? id})
      : jpg = flat,
        id = id ?? newId();

  /// 보관함 파일 이름에 쓰는 고유 번호
  final String id;

  /// 촬영 원본과 검출 결과 (자르기 화면에서 다시 쓴다). 모자이크하면 모자이크된 편 이미지로 바뀐다.
  Detection det;
  PageShape shape;

  /// 양면 사진이면 0=왼쪽, 1=오른쪽. 한 쪽이면 0.
  int part;
  Uint8List flat;
  ScanMode mode = ScanMode.original;
  int quarterTurns = 0;

  /// 필터 강도 0~1
  double strength = 1;

  /// 자동 정리(손가락·그림자·빛 반사)를 했는지, 되돌리기용 원래 이미지 (앱을 켜 있는 동안만)
  bool cleaned = false;
  Uint8List? rawFlat;

  /// 배경 제거 마스크(PNG, 편 이미지 크기·방향, 흰색=남김). 있으면 최종 이미지의 배경이 흰색으로 바뀐다.
  Uint8List? cutMask;

  /// 페이지에 얹은 서명들
  final List<Stamp> stamps = [];

  /// 손글씨·형광펜·글자 상자 (편 이미지 기준 0~1 좌표, 서명과 별도)
  List<Annotation> annotations = [];
  Uint8List jpg;
  OcrResult? ocr;

  /// 페이지 메모 (없으면 빈 글자)
  String memo = '';

  /// 필터·회전을 다시 입힌다. 글자 인식 결과는 위치가 바뀌므로 지운다.
  Future<void> render() async {
    var out = mode == ScanMode.original && quarterTurns % 4 == 0
        ? flat
        : await compute(renderPage, (flat, mode, quarterTurns, null, strength));
    if (cutMask != null) out = await compute(applyCut, (out, cutMask!, quarterTurns));
    // 주석: 필터·회전 뒤, 서명 앞
    if (annotations.isNotEmpty) {
      final texts = <(Uint8List, double, double, double, double, int)>[];
      for (final a in annotations) {
        if (!a.isText) continue;
        final (extra, r) = textPlacement(a, quarterTurns);
        texts.add((a.png!, r.$1, r.$2, r.$3, r.$4, extra));
      }
      out = await compute(annotatePage, (out, quarterTurns, [for (final a in annotations) if (!a.isText) a], texts));
    }
    if (stamps.isNotEmpty) {
      out = await compute(stampPage, (
        out,
        [for (final s in stamps) (s.png, s.rect.left, s.rect.top, s.rect.width, s.rect.height, s.turns)],
      ));
    }
    jpg = out;
    ocr = null;
  }
}

var _idSeq = 0;

String newId() => '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}${(_idSeq++).toRadixString(36)}';

/// 문서별 글자 인식 언어. [code]는 doc.json 의 ocrLang 값 (store_codec.dart).
enum OcrLang {
  korean('ko', '한국어·영어', TextRecognitionScript.korean),
  chinese('zh', '중국어', TextRecognitionScript.chinese),
  japanese('ja', '일본어', TextRecognitionScript.japanese),
  devanagari('hi', '데바나가리(힌디어 등)', TextRecognitionScript.devanagiri);

  const OcrLang(this.code, this.label, this.script);
  final String code;
  final String label;
  final TextRecognitionScript script;

  static OcrLang fromCode(String code) => values.firstWhere((l) => l.code == code, orElse: () => korean);
}

/// 아직 받지 않은 언어로 글자 인식을 시도했을 때.
class OcrLangMissing implements Exception {
  OcrLangMissing(this.lang);
  final OcrLang lang;
}

/// 인식기. 기본(한국어)은 한글과 영어(라틴 문자)를 함께 읽고, 다른 언어는 쓸 때만 만들어 쓰고 닫는다.
/// 모든 처리는 휴대폰 안에서.
class Ocr {
  static final _recognizer = TextRecognizer(script: TextRecognitionScript.korean);
  static var _seq = 0;

  /// 페이지 글자 인식. 그림자 없앤 회색 / 원본 색 / 위·아래 확대 조각을 각각 읽어
  /// '글자 수 × 신뢰도'가 가장 높은 결과를 고른다. 위치는 페이지 이미지(jpg) 좌표로 돌려준다.
  static Future<OcrResult> recognize(ScanPage page, {OcrLang lang = OcrLang.korean}) async {
    // 한국어는 예전과 같은 공용 인식기. 다른 언어만 이 호출 동안 따로 만들고 끝나면 닫는다.
    if (lang != OcrLang.korean && !await OcrModules.isInstalled(lang)) throw OcrLangMissing(lang);
    final own = lang == OcrLang.korean ? null : TextRecognizer(script: lang.script);
    try {
      return await _recognize(page, own ?? _recognizer);
    } finally {
      await own?.close();
    }
  }

  static Future<OcrResult> _recognize(ScanPage page, TextRecognizer recognizer) async {
    final groups = await compute(ocrImages, (page.flat, page.quarterTurns));
    final dir = await getTemporaryDirectory();
    OcrResult? best;
    var bestScore = -1.0;
    for (final parts in groups.values) {
      final lines = <(OcrLine, double)>[];
      for (final (png, scale, ox, oy) in parts) {
        final file = File('${dir.path}/ocr_${_seq++}.png');
        await file.writeAsBytes(png);
        try {
          final result = await recognizer.processImage(InputImage.fromFilePath(file.path));
          for (final block in result.blocks) {
            for (final line in block.lines) {
              if (line.text.trim().isEmpty) continue;
              final b = line.boundingBox;
              final box = Rect.fromLTRB(
                  b.left / scale + ox, b.top / scale + oy, b.right / scale + ox, b.bottom / scale + oy);
              // 조각이 겹치는 띠에서 이미 읽은 줄은 건너뛴다
              final dup = lines.any((e) {
                final o = e.$1.box.intersect(box);
                return o.width > 0 && o.height > 0 && o.width * o.height > 0.4 * box.width * box.height;
              });
              if (!dup) lines.add((OcrLine(line.text, box), line.confidence ?? 0.7));
            }
          }
        } finally {
          file.delete().ignore();
        }
      }
      final score = lines.fold<double>(0, (s, e) => s + e.$1.text.replaceAll(' ', '').length * e.$2);
      if (score > bestScore) {
        bestScore = score;
        // 읽는 순서는 인식기가 묶은 문단 순서 그대로 (2단 문서가 섞이지 않게)
        best = OcrResult([for (final e in lines) e.$1]);
      }
    }
    return best ?? OcrResult([]);
  }
}
