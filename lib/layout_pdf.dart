// 콜라주·ID 카드 PDF 만들기. package:pdf 만 쓴다(Flutter 없음). 좌표는 layout_calc.dart 가 정한다.
// tool_tests/output_test 에서 이 파일로 만든 PDF 를 Python 으로 열어 상자 크기를 잰다.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'layout_calc.dart';

/// 페이지 사진 [jpgs]를 한 장에 [n]칸씩 A4 격자에 넣은 PDF. 사진이 칸보다 많으면 A4가 여러 장이 된다.
/// [prepare]는 문서를 만든 직후 불린다(암호 걸기 등).
Future<Uint8List> buildCollagePdf(List<Uint8List> jpgs, int n,
    {String title = '', void Function(pw.Document doc)? prepare, PdfVersion version = PdfVersion.pdf_1_5}) async {
  final doc = pw.Document(title: title, creator: '북스캔', version: version);
  prepare?.call(doc);
  final imgs = [for (final j in jpgs) pw.MemoryImage(j)];
  for (final (a, b) in collageChunks(imgs.length, n)) {
    final part = imgs.sublist(a, b);
    final cells = collageLayout([for (final i in part) (i.width!, i.height!)], n);
    doc.addPage(pw.Page(
      pageFormat: const PdfPageFormat(kA4W, kA4H),
      margin: pw.EdgeInsets.zero,
      build: (_) => pw.Stack(children: [
        for (var i = 0; i < part.length; i++)
          pw.Positioned(
              left: cells[i]!.x,
              top: cells[i]!.y,
              child: pw.Image(part[i], width: cells[i]!.w, height: cells[i]!.h, fit: pw.BoxFit.fill)),
      ]),
    ));
  }
  return doc.save();
}

/// ID 카드 PDF: 앞면(첫 사진)·뒷면(둘째 사진)을 85.6x54mm 실제 크기로 A4 위아래에 놓는다.
/// 사진이 1장이면 앞면만. 상자에 가는 선 테두리를 그려 오릴 자리를 알려 준다.
Future<Uint8List> buildIdCardPdf(List<Uint8List> jpgs,
    {String title = '', void Function(pw.Document doc)? prepare, PdfVersion version = PdfVersion.pdf_1_5}) async {
  final doc = pw.Document(title: title, creator: '북스캔', version: version);
  prepare?.call(doc);
  final boxes = idCardBoxes();
  final imgs = [for (final j in jpgs.take(2)) pw.MemoryImage(j)];
  doc.addPage(pw.Page(
    pageFormat: const PdfPageFormat(kA4W, kA4H),
    margin: pw.EdgeInsets.zero,
    build: (_) => pw.Stack(children: [
      for (var i = 0; i < imgs.length; i++) ...() {
        final box = boxes[i];
        final fit = idCardFit(imgs[i].width!, imgs[i].height!, box);
        final r = fit.rect;
        return <pw.Widget>[
          pw.Positioned(
              left: r.x,
              top: r.y,
              child: fit.rotated
                  // 세로로 찍힌 사진은 시계 방향으로 90도 돌려 가로로 눕힌다 (상자 크기는 그대로)
                  ? pw.Transform.rotateBox(
                      angle: -math.pi / 2,
                      child: pw.Image(imgs[i], width: r.h, height: r.w, fit: pw.BoxFit.fill))
                  : pw.Image(imgs[i], width: r.w, height: r.h, fit: pw.BoxFit.fill)),
          pw.Positioned(
              left: box.x,
              top: box.y,
              child: pw.Container(
                  width: box.w,
                  height: box.h,
                  decoration: pw.BoxDecoration(border: pw.Border.all(color: PdfColors.grey500, width: 0.3)))),
        ];
      }(),
    ]),
  ));
  return doc.save();
}
