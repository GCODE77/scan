import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:test/test.dart';

void main() {
  Archive sample() => Archive()
    ..addFile(ArchiveFile.bytes('a.jpg', Uint8List.fromList(List.generate(3000, (i) => i % 251))))
    ..addFile(ArchiveFile.bytes('b.txt', Uint8List.fromList([1, 2, 3, 4, 5])));

  test('암호 ZIP: 맞는 암호로 풀리고 내용이 같다', () {
    final bytes = ZipEncoder(password: 'Pass123!').encode(sample());
    final out = ZipDecoder().decodeBytes(bytes, password: 'Pass123!');
    expect(out.length, 2);
    expect(out.findFile('b.txt')!.content, [1, 2, 3, 4, 5]);
    expect((out.findFile('a.jpg')!.content as List<int>).length, 3000);
  });

  test('암호 ZIP: 틀린 암호는 실패', () {
    final bytes = ZipEncoder(password: 'Pass123!').encode(sample());
    expect(() {
      final out = ZipDecoder().decodeBytes(bytes, password: 'wrong');
      for (final f in out) {
        f.content;
      }
    }, throwsA(anything));
  });

  test('암호를 안 주면 보통 ZIP', () {
    final bytes = ZipEncoder().encode(sample());
    final out = ZipDecoder().decodeBytes(bytes);
    expect(out.length, 2);
    expect(out.findFile('b.txt')!.content, [1, 2, 3, 4, 5]);
  });
}
