// 셀 표를 엑셀 파일(.xlsx = ZIP + XML)로 만드는 순수 함수. 페이지마다 시트 하나.
// 모든 셀은 글자(inlineStr)로 쓴다. 숫자 변환은 하지 않는다.
import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'text_export.dart' show xmlEscape;

/// 0부터 센 열 번호를 엑셀 열 이름으로 (0 -> A, 25 -> Z, 26 -> AA).
String xlsxColName(int c) {
  var n = c + 1;
  final b = <int>[];
  while (n > 0) {
    final r = (n - 1) % 26;
    b.add(0x41 + r);
    n = (n - 1) ~/ 26;
  }
  return String.fromCharCodes(b.reversed);
}

String _sheetXml(List<List<String>> table) {
  final b = StringBuffer('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>');
  for (var r = 0; r < table.length; r++) {
    final cells = StringBuffer();
    for (var c = 0; c < table[r].length; c++) {
      final t = table[r][c];
      if (t.isEmpty) continue;
      cells.write('<c r="${xlsxColName(c)}${r + 1}" t="inlineStr"><is><t xml:space="preserve">${xmlEscape(t)}</t></is></c>');
    }
    if (cells.isEmpty) continue;
    b.write('<row r="${r + 1}">$cells</row>');
  }
  b.write('</sheetData></worksheet>');
  return b.toString();
}

/// 시트 이름: 엑셀 규칙(31자 이내, : \ / ? * [ ] 금지)에 맞춘다.
String xlsxSheetName(String s) {
  final t = s.replaceAll(RegExp(r'[:\\/?*\[\]]'), '-').trim();
  final cut = t.runes.take(31).toList();
  return cut.isEmpty ? 'Sheet' : String.fromCharCodes(cut);
}

/// [sheets]의 각 표가 시트 하나. 비어 있으면 빈 시트 하나를 만든다. 시트 이름은 "이름 1", "이름 2"…
Uint8List buildXlsxBytes(List<List<List<String>>> sheets, {String sheetName = '페이지'}) {
  final tables = sheets.isEmpty ? <List<List<String>>>[[]] : sheets;
  Uint8List u(String s) => Uint8List.fromList(utf8.encode(s));
  const head = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>';
  final ct = StringBuffer('$head<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
      '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
      '<Default Extension="xml" ContentType="application/xml"/>'
      '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>');
  final wb = StringBuffer('$head<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
      'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets>');
  final rels = StringBuffer('$head<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">');
  final z = Archive();
  for (var i = 0; i < tables.length; i++) {
    final n = i + 1;
    ct.write('<Override PartName="/xl/worksheets/sheet$n.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>');
    wb.write('<sheet name="${xmlEscape(xlsxSheetName('$sheetName $n'))}" sheetId="$n" r:id="rId$n"/>');
    rels.write('<Relationship Id="rId$n" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet$n.xml"/>');
    z.addFile(ArchiveFile.bytes('xl/worksheets/sheet$n.xml', u(_sheetXml(tables[i]))));
  }
  ct.write('</Types>');
  wb.write('</sheets></workbook>');
  rels.write('</Relationships>');
  z
    ..addFile(ArchiveFile.bytes('[Content_Types].xml', u(ct.toString())))
    ..addFile(ArchiveFile.bytes(
        '_rels/.rels',
        u('$head<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
            '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>'
            '</Relationships>')))
    ..addFile(ArchiveFile.bytes('xl/workbook.xml', u(wb.toString())))
    ..addFile(ArchiveFile.bytes('xl/_rels/workbook.xml.rels', u(rels.toString())));
  return Uint8List.fromList(ZipEncoder().encode(z));
}
