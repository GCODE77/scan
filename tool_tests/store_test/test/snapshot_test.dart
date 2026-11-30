import 'dart:io';

import 'package:store_test/docs_snapshot.dart';
import 'package:test/test.dart';

void writeDoc(String base, String id, {Map<String, String> extra = const {}}) {
  final d = Directory('$base/docs/$id')..createSync(recursive: true);
  File('${d.path}/doc.json').writeAsStringSync('{"id":"$id"}');
  File('${d.path}/page_a.jpg').writeAsBytesSync(List.filled(100, 7));
  extra.forEach((k, v) => File('${d.path}/$k').writeAsStringSync(v));
}

String read(String p) => File(p).readAsStringSync();

void main() {
  late Directory tmp;
  late String base;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('snap_');
    base = tmp.path.replaceAll('\\', '/');
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  test('dirSize / hasAnyDoc', () {
    expect(dirSize(Directory('$base/없음')), 0);
    expect(hasAnyDoc(Directory('$base/docs')), false);
    writeDoc(base, 'd1');
    expect(dirSize(Directory('$base/docs')), 100 + '{"id":"d1"}'.length);
    expect(hasAnyDoc(Directory('$base/docs')), true);
    Directory('$base/docs/빈폴더').createSync();
    expect(hasAnyDoc(Directory('$base/docs')), true);
  });

  test('doc.json 없는 폴더만 있으면 hasAnyDoc false', () {
    Directory('$base/docs/x').createSync(recursive: true);
    expect(hasAnyDoc(Directory('$base/docs')), false);
  });

  test('사본 만들기: 파일 그대로, .tmp 제외, 임시 폴더 안 남음', () {
    writeDoc(base, 'd1', extra: {'doc.json.tmp': 'x', 'thumb.jpg': 'T'});
    writeDoc(base, 'd2');
    expect(makeSnapshot(base), true);
    expect(snapshotExists(base), true);
    expect(Directory('$base/$kSnapshotTmp').existsSync(), false);
    expect(File('$base/$kSnapshotDir/d1/doc.json.tmp').existsSync(), false);
    expect(read('$base/$kSnapshotDir/d1/thumb.jpg'), 'T');
    expect(read('$base/$kSnapshotDir/d2/doc.json'), '{"id":"d2"}');
    expect(dirSize(Directory('$base/$kSnapshotDir/d2')), dirSize(Directory('$base/docs/d2')));
    expect(read('$base/docs/d1/doc.json.tmp'), 'x'); // 원본은 그대로
  });

  test('사본이 이미 있으면 건드리지 않음', () {
    writeDoc(base, 'd1');
    makeSnapshot(base);
    File('$base/docs/d1/doc.json').writeAsStringSync('{"id":"changed"}');
    writeDoc(base, 'd9');
    expect(makeSnapshot(base), true);
    expect(read('$base/$kSnapshotDir/d1/doc.json'), '{"id":"d1"}');
    expect(Directory('$base/$kSnapshotDir/d9').existsSync(), false);
  });

  test('중간에 남은 임시 폴더는 지우고 다시 만듦', () {
    writeDoc(base, 'd1');
    Directory('$base/$kSnapshotTmp/old').createSync(recursive: true);
    expect(makeSnapshot(base), true);
    expect(Directory('$base/$kSnapshotTmp').existsSync(), false);
    expect(Directory('$base/$kSnapshotDir/old').existsSync(), false);
  });

  test('원본 폴더가 없으면 실패하고 사본도 안 생김', () {
    expect(makeSnapshot(base), false);
    expect(snapshotExists(base), false);
    expect(Directory('$base/$kSnapshotTmp').existsSync(), false);
  });

  test('표시 파일', () {
    expect(markerExists(base), false);
    writeMarker(base, 'ok');
    expect(markerExists(base), true);
    expect(read('$base/$kSnapshotMarker'), 'ok');
  });

  test('되돌리기: 사본이 docs 가 되고 지금 문서는 사라짐', () {
    writeDoc(base, 'd1');
    makeSnapshot(base);
    writeDoc(base, 'new');
    File('$base/docs/d1/doc.json').writeAsStringSync('{"id":"broken"}');
    expect(restoreSnapshot(base), true);
    expect(read('$base/docs/d1/doc.json'), '{"id":"d1"}');
    expect(Directory('$base/docs/new').existsSync(), false);
    expect(Directory('$base/$kReplacedDir').existsSync(), false);
    expect(snapshotExists(base), false); // 이름이 바뀌었으므로
  });

  test('사본이 없으면 되돌리기는 false 이고 docs 는 그대로', () {
    writeDoc(base, 'd1');
    expect(restoreSnapshot(base), false);
    expect(read('$base/docs/d1/doc.json'), '{"id":"d1"}');
  });

  test('docs 가 없어도 되돌리기 성공, 남은 replaced 폴더는 정리', () {
    writeDoc(base, 'd1');
    makeSnapshot(base);
    Directory('$base/docs').deleteSync(recursive: true);
    Directory('$base/$kReplacedDir/zz').createSync(recursive: true);
    expect(restoreSnapshot(base), true);
    expect(read('$base/docs/d1/doc.json'), '{"id":"d1"}');
    expect(Directory('$base/$kReplacedDir').existsSync(), false);
  });

  test('다른 docs 폴더를 지정해 사본 만들기', () {
    final other = Directory('$base/elsewhere/d7')..createSync(recursive: true);
    File('${other.path}/doc.json').writeAsStringSync('{}');
    expect(makeSnapshot(base, docs: Directory('$base/elsewhere')), true);
    expect(File('$base/$kSnapshotDir/d7/doc.json').existsSync(), true);
  });
}
