// 사용: dart run bin/make_layout_pdf.dart <출력폴더>
// 앱과 같은 layout_pdf.dart 로 시험 PDF 를 만든다: id_card.pdf(가로 사진 2장), id_card_portrait.pdf(세로 사진 2장),
// id_card_one.pdf(1장), id_card_wide.pdf(비율이 다른 사진), collage2/4/6/9.pdf, collage_multi.pdf, collage_mixed.pdf
import 'dart:io';
import 'dart:typed_data';

import 'package:image/image.dart' as im;
import 'package:output_test/layout_pdf.dart';

Uint8List jpg(int w, int h, int shade) {
  final i = im.Image(width: w, height: h);
  im.fill(i, color: im.ColorRgb8(shade, 255 - shade, 128));
  im.drawRect(i, x1: 0, y1: 0, x2: w - 1, y2: h - 1, color: im.ColorRgb8(0, 0, 0), thickness: 4);
  return Uint8List.fromList(im.encodeJpg(i, quality: 80));
}

Future<void> main(List<String> a) async {
  final d = Directory(a[0])..createSync(recursive: true);
  void put(String n, Uint8List b) => File('${d.path}/$n').writeAsBytesSync(b);
  put('id_card.pdf', await buildIdCardPdf([jpg(856, 540, 40), jpg(856, 540, 200)]));
  put('id_card_portrait.pdf', await buildIdCardPdf([jpg(540, 856, 40), jpg(540, 856, 200)]));
  put('id_card_one.pdf', await buildIdCardPdf([jpg(856, 540, 40)]));
  put('id_card_wide.pdf', await buildIdCardPdf([jpg(1200, 900, 40), jpg(1200, 900, 200)]));
  final pages = [for (var i = 0; i < 11; i++) jpg(600, 850, i * 20)];
  put('collage4.pdf', await buildCollagePdf(pages.take(4).toList(), 4));
  put('collage6.pdf', await buildCollagePdf(pages.take(6).toList(), 6));
  put('collage9.pdf', await buildCollagePdf(pages.take(7).toList(), 9)); // 7장 -> 빈칸 2
  put('collage2.pdf', await buildCollagePdf(pages.take(2).toList(), 2));
  put('collage_multi.pdf', await buildCollagePdf(pages, 4)); // 11장 -> A4 3장
  put('collage_mixed.pdf', await buildCollagePdf([jpg(900, 600, 10), jpg(600, 850, 90), jpg(500, 500, 150)], 4));
}
