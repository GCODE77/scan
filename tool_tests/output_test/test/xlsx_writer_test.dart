import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:output_test/xlsx_writer.dart';
import 'package:test/test.dart';

String fileText(Archive z, String name) => utf8.decode(z.findFile(name)!.content as List<int>);

/// 시트 XML 에서 (셀 이름 -> 글자)를 읽는다. 이스케이프를 되돌린다.
Map<String, String> readCells(String xml) {
  final out = <String, String>{};
  final re = RegExp(r'<c r="([A-Z]+[0-9]+)" t="inlineStr"><is><t xml:space="preserve">(.*?)</t></is></c>', dotAll: true);
  for (final m in re.allMatches(xml)) {
    out[m.group(1)!] = m.group(2)!.replaceAll('&lt;', '<').replaceAll('&gt;', '>').replaceAll('&amp;', '&');
  }
  return out;
}

void main() {
  test('열 이름', () {
    expect([0, 1, 25, 26, 27, 51, 52, 701, 702].map(xlsxColName).toList(),
        ['A', 'B', 'Z', 'AA', 'AB', 'AZ', 'BA', 'ZZ', 'AAA']);
  });

  test('ZIP 구조와 셀 값', () {
    final t = [
      ['번호', '품명', '수량'],
      ['1', '볼펜', '10'],
      ['2', '', '25'],
    ];
    final z = ZipDecoder().decodeBytes(buildXlsxBytes([t]));
    final names = z.files.map((f) => f.name).toSet();
    expect(names, containsAll(['[Content_Types].xml', '_rels/.rels', 'xl/workbook.xml', 'xl/_rels/workbook.xml.rels', 'xl/worksheets/sheet1.xml']));
    final cells = readCells(fileText(z, 'xl/worksheets/sheet1.xml'));
    expect(cells['A1'], '번호');
    expect(cells['C1'], '수량');
    expect(cells['B2'], '볼펜');
    expect(cells['C3'], '25');
    expect(cells.containsKey('B3'), isFalse, reason: '빈 칸은 쓰지 않는다');
    expect(cells.length, 8);
  });

  test('모든 XML 이 올바른 문서 (닫힘 짝)', () {
    final z = ZipDecoder().decodeBytes(buildXlsxBytes([
      [
        ['a', 'b']
      ],
      [
        ['c']
      ]
    ]));
    for (final f in z.files) {
      final s = fileText(z, f.name);
      expect(s.startsWith('<?xml'), isTrue, reason: f.name);
      // 열고 닫는 태그 수 (자기 닫힘 제외)
      final open = RegExp(r'<[A-Za-z][^>]*[^/]>').allMatches(s).length;
      final close = RegExp(r'</[A-Za-z:]+>').allMatches(s).length;
      expect(open, close, reason: f.name);
    }
  });

  test('이스케이프: & < > 따옴표 줄바꿈 제어문자', () {
    final t = [
      ['A&B', '<tag>', '"q" \'s\''],
      ['줄1\n줄2', 'x\u0001y', ' 앞뒤 공백 '],
      ['1 > 0 && 2 < 3', '</t></is></c>', '&amp;'],
    ];
    final z = ZipDecoder().decodeBytes(buildXlsxBytes([t]));
    final xml = fileText(z, 'xl/worksheets/sheet1.xml');
    expect(xml.contains('<tag>'), isFalse);
    expect(xml.contains('A&B'), isFalse);
    expect(xml.contains('\u0001'), isFalse);
    final cells = readCells(xml);
    expect(cells['A1'], 'A&B');
    expect(cells['B1'], '<tag>');
    expect(cells['C1'], '"q" \'s\'');
    expect(cells['A2'], '줄1\n줄2');
    expect(cells['B2'], 'xy');
    expect(cells['C2'], ' 앞뒤 공백 ');
    expect(cells['A3'], '1 > 0 && 2 < 3');
    expect(cells['B3'], '</t></is></c>');
    expect(cells['C3'], '&amp;');
  });

  test('페이지마다 시트 하나, 이름은 겹치지 않음', () {
    final z = ZipDecoder().decodeBytes(buildXlsxBytes([
      [
        ['1']
      ],
      [],
      [
        ['3']
      ]
    ]));
    final wb = fileText(z, 'xl/workbook.xml');
    final names = RegExp(r'<sheet name="([^"]*)"').allMatches(wb).map((m) => m.group(1)).toList();
    expect(names, ['페이지 1', '페이지 2', '페이지 3']);
    for (var i = 1; i <= 3; i++) {
      expect(z.findFile('xl/worksheets/sheet$i.xml'), isNotNull);
    }
    expect(readCells(fileText(z, 'xl/worksheets/sheet3.xml'))['A1'], '3');
    expect(readCells(fileText(z, 'xl/worksheets/sheet2.xml')), isEmpty);
    final ct = fileText(z, '[Content_Types].xml');
    expect('worksheets/sheet'.allMatches(ct).length, 3);
  });

  test('표가 하나도 없어도 빈 시트 한 개', () {
    final z = ZipDecoder().decodeBytes(buildXlsxBytes([]));
    expect(z.findFile('xl/worksheets/sheet1.xml'), isNotNull);
  });

  test('시트 이름 규칙', () {
    expect(xlsxSheetName('a:b/c'), 'a-b-c');
    expect(xlsxSheetName('가' * 40).runes.length, 31);
    expect(xlsxSheetName('  '), 'Sheet');
  });
}
