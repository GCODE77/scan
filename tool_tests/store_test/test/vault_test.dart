// 비밀폴더: 목록·폴더 칩·검색·백업 대상 계산, 그리고 locked 를 다른 직접 쓰기 경로가 지우지 않는지.
import 'dart:convert';

import 'package:store_test/doc_search.dart';
import 'package:store_test/store_codec.dart';
import 'package:store_test/vault_calc.dart';
import 'package:test/test.dart';

import 'samples.dart';

class D {
  D(this.id, this.locked, this.folder, {this.name = '', this.ocr = ''});
  final String id;
  final bool locked;
  final String? folder;
  final String name;
  final String ocr;
}

final all = [
  D('a', false, null, name: '일반 영수증', ocr: '합계 1000'),
  D('b', true, null, name: '비밀 통장', ocr: '합계 9999'),
  D('c', false, '업무', name: '업무 문서'),
  D('d', true, '업무', name: '비밀 업무'),
  D('e', true, '개인', name: '비밀 개인'),
  D('f', false, '업무', name: '업무 2'),
];

List<String> ids(Iterable<D> l) => [for (final d in l) d.id];

void main() {
  bool lk(D d) => d.locked;
  String? fo(D d) => d.folder;

  group('목록 거르기', () {
    test('보통 화면은 잠긴 문서가 하나도 없다', () {
      expect(ids(listedDocs(all, lk, vaultOpen: false)), ['a', 'c', 'f']);
    });
    test('비밀폴더 화면은 잠긴 문서만', () {
      expect(ids(listedDocs(all, lk, vaultOpen: true)), ['b', 'd', 'e']);
    });
    test('두 화면을 합치면 전체이고 겹치지 않는다', () {
      final n = listedDocs(all, lk, vaultOpen: false), v = listedDocs(all, lk, vaultOpen: true);
      expect(n.length + v.length, all.length);
      expect({...ids(n)}.intersection({...ids(v)}), isEmpty);
    });
    test('빈 목록', () {
      expect(listedDocs(<D>[], lk, vaultOpen: false), isEmpty);
      expect(listedDocs(<D>[], lk, vaultOpen: true), isEmpty);
    });
  });

  group('폴더 칩과 개수', () {
    test('보통 화면: 잠긴 문서만 있는 폴더(개인)는 칩에서 빠진다', () {
      expect(listedFolders(all, lk, fo, vaultOpen: false), ['업무']);
      expect(listedFolderCounts(all, lk, fo, vaultOpen: false), {null: 1, '업무': 2});
    });
    test('비밀폴더 화면: 잠긴 문서의 폴더만, 개수도 잠긴 문서만', () {
      expect(listedFolders(all, lk, fo, vaultOpen: true), ['개인', '업무']);
      expect(listedFolderCounts(all, lk, fo, vaultOpen: true), {null: 1, '업무': 1, '개인': 1});
    });
    test('문서 수 합계', () {
      final n = listedFolderCounts(all, lk, fo, vaultOpen: false).values.fold<int>(0, (a, b) => a + b);
      expect(n, 3);
    });
  });

  group('검색 대상', () {
    List<String> search(String q, {required bool vaultOpen}) {
      final terms = searchTerms(q);
      return [
        for (final d in listedDocs(all, lk, vaultOpen: vaultOpen))
          if (searchDoc(SearchDoc(name: d.name, pageTexts: [d.ocr]), terms) != null) d.id
      ];
    }

    test('보통 화면 검색에는 잠긴 문서의 이름·본문이 나오지 않는다', () {
      expect(search('비밀', vaultOpen: false), isEmpty);
      expect(search('9999', vaultOpen: false), isEmpty);
      expect(search('합계', vaultOpen: false), ['a']);
    });
    test('비밀폴더 안 검색은 잠긴 문서만 찾는다', () {
      expect(search('합계', vaultOpen: true), ['b']);
      expect(search('영수증', vaultOpen: true), isEmpty);
    });
  });

  group('백업 대상', () {
    test('잠긴 문서가 하나라도 있으면 암호 필수', () {
      expect(backupNeedsPassword([false, false, true]), true);
      expect(backupNeedsPassword([for (final d in all) d.locked]), true);
      expect(backupNeedsPassword([false, false]), false);
      expect(backupNeedsPassword(<bool>[]), false);
      // 일반 문서만 고른 선택 백업은 암호 강제 없음
      expect(backupNeedsPassword([for (final d in all.where((d) => !d.locked)) d.locked]), false);
    });
    test('암호 입력 검사', () {
      expect(checkBackupPassword('', ''), isNotNull);
      expect(checkBackupPassword('abc', 'abc'), contains('4자'));
      expect(checkBackupPassword('abcd', 'abce'), contains('다릅니다'));
      expect(checkBackupPassword('abcd', 'abcd'), isNull);
      expect(checkBackupPassword('가나다라', '가나다라'), isNull);
    });
  });

  group('locked 보존', () {
    final s = allSamples().firstWhere((s) => s.label == '잠긴 문서+폴더+태그');
    DocData load() => docFromJson(jsonDecode(jsonEncode(s.json)) as Map<String, dynamic>);

    test('폴더·태그·원본 줄이기 같은 직접 쓰기 뒤에도 locked 가 남는다', () {
      final d = load();
      expect(d.locked, true);
      expect(withFolder(d, '새폴더').locked, true);
      expect(withFolder(d, null).locked, true);
      expect(withTags(d, ['z']).locked, true);
      expect(scaledDoc(d, {'s33': 0.5}).locked, true);
      expect(d.copyWith(name: 'x', pages: d.pages).locked, true);
    });
    test('withLocked 로 켜고 끄면 키가 생기고 사라진다', () {
      final d = load();
      final off = withLocked(d, false);
      expect(off.locked, false);
      expect(jsonDecode(docToJsonString(off)).containsKey('locked'), false);
      final on = withLocked(off, true);
      expect(jsonDecode(docToJsonString(on))['locked'], true);
      expect(docToJsonString(on), docToJsonString(d));
    });
    test('locked 가 true 가 아닌 값(글자 "true", 1, null)은 잠금으로 읽지 않는다', () {
      for (final v in <Object?>['true', 1, null, 'yes', [], {}]) {
        final j = jsonDecode(jsonEncode(s.json)) as Map<String, dynamic>;
        j['locked'] = v;
        expect(docFromJson(j).locked, false, reason: '$v');
        expect(docHeaderFromJson(j).locked, false, reason: '$v');
      }
    });
    test('머리 정보도 locked 를 읽는다', () {
      expect(docHeaderFromJson(jsonDecode(jsonEncode(s.json)) as Map<String, dynamic>).locked, true);
    });
  });
}
