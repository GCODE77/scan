// 사용: dart run bin/make_zip.dart <출력.zip> <암호>
// 앱(save_sheet.dart runSave)과 같은 호출 ZipEncoder(password:).encode 로 암호 ZIP을 만든다.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';

void main(List<String> a) {
  final z = Archive()
    ..addFile(ArchiveFile.bytes('hello_001.jpg', Uint8List.fromList(List.generate(5000, (i) => (i * 7) % 256))))
    ..addFile(ArchiveFile.bytes('memo.txt', Uint8List.fromList(utf8.encode('북스캔 암호 ZIP 시험\n' * 20))));
  File(a[0]).writeAsBytesSync(ZipEncoder(password: a[1]).encode(z));
}
