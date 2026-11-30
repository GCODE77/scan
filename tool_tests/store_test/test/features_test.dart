import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:store_test/doc_search.dart';
import 'package:store_test/text_export.dart';
import 'package:test/test.dart';

void main() {
  group('태그', () {
    test('cleanTag', () {
      expect(cleanTag('  #  세금  '), '세금');
      expect(cleanTag('##a'), 'a');
      expect(cleanTag('a   b\tc'), 'a b c');
      expect(cleanTag('   '), isNull);
      expect(cleanTag('#'), isNull);
      expect(cleanTag('가' * 25), '가' * 20);
      expect(cleanTag('${'a' * 19} bbb'), 'a' * 19); // 자른 뒤 끝 공백 제거
    });
    test('parseTagInput / normalizeTags', () {
      expect(parseTagInput('세금, Receipt\n2026，세금,, receipt'), ['세금', 'Receipt', '2026']);
      expect(parseTagInput('with space, b'), ['with space', 'b']);
      expect(normalizeTags(['A', 'a', ' #A ', 'b']), ['A', 'b']);
      expect(parseTagInput(''), isEmpty);
    });
    test('applyTagChanges / allTags / hasTag', () {
      expect(applyTagChanges(['A', 'b'], add: ['c', 'B'], remove: ['a']), ['b', 'c']);
      expect(applyTagChanges(['A'], remove: ['#a']), isEmpty);
      expect(allTags([
        ['b', 'A'],
        ['a', 'C']
      ]), ['A', 'b', 'C']);
      expect(hasTag(['Abc'], 'aBC'), true);
      expect(hasTag(['Abc'], 'ab'), false);
    });
  });

  group('검색', () {
    final d = SearchDoc(
      name: '세금 영수증',
      tags: ['Receipt', '업무'],
      memo: '분기 정산 자료',
      pageTexts: ['첫 장 본문 합계 12,000원', null, 'Second Page Hello World'],
      pageMemos: ['', '두번째 메모 확인', ''],
    );
    String? w(String q) => searchDoc(d, searchTerms(q))?.where;
    test('searchTerms', () {
      expect(searchTerms('  A  b\n c '), ['a', 'b', 'c']);
      expect(searchTerms('   '), isEmpty);
    });
    test('맞은 곳 우선순위', () {
      expect(w('영수증'), '이름');
      expect(w('receipt'), '태그');
      expect(w('정산'), '문서 메모');
      expect(w('확인'), '페이지 메모');
      expect(w('hello'), '본문');
      expect(searchDoc(d, searchTerms('hello'))!.page, 3);
      expect(searchDoc(d, searchTerms('확인'))!.page, 2);
      expect(searchDoc(d, searchTerms('합계'))!.page, 1);
    });
    test('모든 용어가 있어야 맞음 (곳이 달라도)', () {
      expect(w('영수증 hello'), '이름');
      expect(w('정산 합계'), '문서 메모');
      expect(w('hello 없는말'), isNull);
      expect(w('없는말'), isNull);
    });
    test('빈 검색어는 이름 결과', () {
      expect(searchDoc(d, [])!.where, '이름');
    });
    test('대소문자 무시, 인식 안 된 페이지는 본문 없음', () {
      expect(w('HELLO WORLD'), '본문');
      expect(d.ocrMissing, 1);
      final n = SearchDoc(name: 'x', pageTexts: [null]);
      expect(searchDoc(n, ['a']), isNull);
    });
    test('snippetAround / SearchHit.line', () {
      final long = '가' * 30 + '찾는말' + '나' * 40;
      final s = snippetAround(long, ['찾는말']);
      expect(s.startsWith('…'), true);
      expect(s.endsWith('…'), true);
      expect(s.contains('찾는말'), true);
      expect(snippetAround('짧은 글', ['없음']), '짧은 글');
      expect(snippetAround('줄\n바꿈  많은', ['많은']), '줄 바꿈 많은');
      expect(SearchHit('이름', null, '').line, '');
      expect(SearchHit('문서 메모', null, 'x').line, '문서 메모: x');
      expect(SearchHit('본문', 2, 'x').line, '본문 p.2: x');
    });
  });

  group('TXT / DOCX', () {
    const pages = [ExportPage('첫 장\n둘째 줄', '장 메모'), ExportPage('', ''), ExportPage('3장 & <b>', '  ')];
    test('hasAnyMemo', () {
      expect(hasAnyMemo('', pages), true);
      expect(hasAnyMemo('doc', const [ExportPage('a')]), true);
      expect(hasAnyMemo(' ', const [ExportPage('a', ' ')]), false);
    });
    test('TXT 메모 끔', () {
      expect(buildTxtText(pages, docMemo: '문서', includeMemo: false),
          '── 1페이지 ──\n첫 장\n둘째 줄\n\n── 2페이지 ──\n\n\n── 3페이지 ──\n3장 & <b>');
    });
    test('TXT 메모 켬', () {
      expect(buildTxtText(pages, docMemo: '문서', includeMemo: true),
          '── 문서 메모 ──\n문서\n\n── 1페이지 ──\n첫 장\n둘째 줄\n[메모] 장 메모\n\n── 2페이지 ──\n\n\n── 3페이지 ──\n3장 & <b>');
      // 메모가 없으면 켜도 끈 것과 같다
      const plain = [ExportPage('a'), ExportPage('b')];
      expect(buildTxtText(plain, includeMemo: true), buildTxtText(plain));
    });
    test('TXT 바이트는 BOM 으로 시작', () {
      final b = buildTxtBytes(pages);
      expect(b.sublist(0, 3), [0xEF, 0xBB, 0xBF]);
      expect(utf8.decode(b.sublist(3)), buildTxtText(pages));
    });
    test('xmlEscape', () {
      expect(xmlEscape('a&b<c>d'), 'a&amp;b&lt;c&gt;d');
      expect(xmlEscape('a\u0000b\u0008c\td\ne'), 'abc\td\ne');
      expect(xmlEscape('😀'), '😀');
      expect(xmlEscape('￾￿'), '');
    });
    String docXml(List<int> bytes) {
      final z = ZipDecoder().decodeBytes(bytes);
      expect(z.files.map((f) => f.name).toSet(), {'[Content_Types].xml', '_rels/.rels', 'word/document.xml'});
      return utf8.decode(z.find('word/document.xml')!.readBytes()!);
    }

    test('DOCX 메모 끔', () {
      final x = docXml(buildDocxBytes(pages, docMemo: '문서 메모'));
      expect(x.contains('장 메모'), false);
      expect(x.contains('문서 메모'), false);
      expect(x.contains('3장 &amp; &lt;b&gt;'), true);
      expect('w:br w:type="page"'.allMatches(x).length, 2);
      expect(x.contains('<w:sectPr/>'), true);
    });
    test('DOCX 메모 켬', () {
      final x = docXml(buildDocxBytes(pages, docMemo: '문서 메모\n둘째', includeMemo: true));
      expect(x.contains('장 메모'), true);
      expect(x.contains('둘째'), true);
      expect(x.contains('<w:b/>'), true);
      expect('w:br w:type="page"'.allMatches(x).length, 3); // 문서 메모 뒤 + 페이지 사이 2
      expect(x.indexOf('문서 메모') < x.indexOf('첫 장'), true);
    });
    test('DOCX 본문은 올바른 XML 글자만', () {
      final x = docXml(buildDocxBytes([const ExportPage('a\u0000b')]));
      expect(x.contains('\u0000'), false);
      expect(x.contains('ab'), true);
    });
    test('페이지 0장', () {
      expect(buildTxtText(const []), '');
      expect(docXml(buildDocxBytes(const [])).contains('<w:body><w:sectPr/>'), true);
    });
  });
}
