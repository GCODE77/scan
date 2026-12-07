// 스토어 스크린샷: lib 의 실제 화면 위젯을 위젯 테스트로 그려 PNG 로 저장한다.
// 플러그인(채널)만 가짜로 대체하고 화면 코드는 건드리지 않는다. 실행은 sync.sh 참고.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:book_scan/card_parse.dart';
import 'package:book_scan/card_screen.dart';
import 'package:book_scan/crop_screen.dart';
import 'package:book_scan/docs_snapshot.dart';
import 'package:book_scan/editor_screen.dart';
import 'package:book_scan/erase_screen.dart';
import 'package:book_scan/main.dart';
import 'package:book_scan/ocr.dart';
import 'package:book_scan/scanner.dart';
import 'package:book_scan/theme.dart';
import 'package:book_scan/translate_models_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'desk_photo.dart';
import 'fake_art.dart';

final _outDir = Platform.environment['SHOT_OUT'] ?? Directory.systemTemp.path;
late Directory _appDir;
/// 1080x1920 화면을 411dp 폭(보통 폰)으로 보이게 하는 배율
const _dpr = 2.625;
final _key = GlobalKey();

Future<void> _loadFonts() async {
  final bytes = File('assets/fonts/NanumGothic-Regular.ttf').readAsBytesSync();
  // 안드로이드 기본 글꼴 이름(Roboto)으로 올려 모든 글자가 나눔고딕으로 나오게 한다
  // 글꼴 이름이 비어 있는 글자(앱바 제목, 버튼 글자)는 테스트 엔진 기본 글꼴(FlutterTest)로 나오므로 거기에도 올린다
  for (final fam in ['Roboto', 'FlutterTest']) {
    final f = FontLoader(fam)..addFont(Future.value(ByteData.sublistView(bytes)));
    await f.load();
  }
  final icons = File('C:/dev/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  if (icons.existsSync()) {
    final i = FontLoader('MaterialIcons')..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync())));
    await i.load();
  }
}

void _mock(Map<String, Future<Object?> Function(MethodCall)> handlers) {
  for (final e in handlers.entries) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(MethodChannel(e.key), e.value);
  }
}

void _phone(WidgetTester t) {
  t.view.physicalSize = const Size(1080, 1920);
  t.view.devicePixelRatio = _dpr;
  addTearDown(t.view.reset);
}

Widget _app(Widget home) => RepaintBoundary(
      key: _key,
      child: MaterialApp(debugShowCheckedModeBanner: false, theme: _theme(), home: home),
    );

/// buildTheme() 은 앱바 제목·버튼 글자에 글꼴 이름이 없어(폰에서는 기본 글꼴) 테스트에서는 네모로 나온다.
/// 그 세 곳에만 글꼴 이름을 붙인다. 색·크기·모양은 앱 그대로.
ThemeData _theme() {
  final t = buildTheme();
  TextStyle? fam(TextStyle? s) => s?.copyWith(fontFamily: 'Roboto');
  return t.copyWith(
    appBarTheme: t.appBarTheme.copyWith(titleTextStyle: fam(t.appBarTheme.titleTextStyle)),
    filledButtonTheme: FilledButtonThemeData(
        style: t.filledButtonTheme.style?.copyWith(textStyle: WidgetStatePropertyAll(fam(t.filledButtonTheme.style?.textStyle?.resolve({}))))),
    outlinedButtonTheme: OutlinedButtonThemeData(
        style: t.outlinedButtonTheme.style?.copyWith(textStyle: WidgetStatePropertyAll(fam(t.outlinedButtonTheme.style?.textStyle?.resolve({}))))),
  );
}

/// 그림 읽기·격자 계산처럼 진짜 비동기가 필요한 일이 끝나도록 기다린다.
Future<void> _settle(WidgetTester t, {int rounds = 4, int ms = 250}) async {
  for (var i = 0; i < rounds; i++) {
    await t.runAsync(() => Future<void>.delayed(Duration(milliseconds: ms)));
    await t.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _shot(WidgetTester t, String name) async {
  // 앱 코드의 디버그 전용 경고(ListTile 배경 등)는 화면에 영향이 없으므로 흘려보낸다
  while (t.takeException() != null) {}
  await t.runAsync(() async {
    final b = _key.currentContext!.findRenderObject() as RenderRepaintBoundary;
    final img = await b.toImage(pixelRatio: _dpr);
    final d = await img.toByteData(format: ui.ImageByteFormat.png);
    File('$_outDir/$name').writeAsBytesSync(d!.buffer.asUint8List());
    img.dispose();
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await _loadFonts();
    _appDir = Directory.systemTemp.createTempSync('shot_app_');
    Directory(_outDir).createSync(recursive: true);
  });

  setUp(() {
    _mock({
      'plugins.flutter.io/path_provider': (c) async => _appDir.path,
      'bookscan/backup': (c) async => 1 << 40,
      'bookscan/share': (c) async => null,
      'bookscan/secure': (c) async => null,
      'bookscan/contacts': (c) async {
        switch (c.method) {
          case 'hasPermission':
            return {'granted': true};
          case 'listAccounts':
            return {
              'status': 'ok',
              'accounts': [
                {'key': 'dev|', 'name': null, 'type': null, 'label': '휴대폰 (기기에만 저장)', 'local': true},
                {'key': 'google|hong', 'name': 'hong@example.com', 'type': 'com.google', 'label': '구글 (hong@example.com)'},
              ],
            };
        }
        return null;
      },
    });
  });

  // 4. 명함을 연락처로 저장
  testWidgets('shot4 card', (t) async {
    _phone(t);
    final jpg = await t.runAsync(() => namecard());
    const lines = [
      CardLine('한빛테크 주식회사', 80, 50, 480, 100),
      CardLine('영업본부 영업1팀', 80, 170, 380, 210),
      CardLine('홍길동', 80, 215, 260, 290),
      CardLine('과장', 330, 242, 400, 285),
      CardLine('M 010-1234-5678', 80, 340, 420, 380),
      CardLine('T 02-000-1234', 80, 385, 360, 420),
      CardLine('F 02-000-1235', 80, 425, 360, 460),
      CardLine('E gildong@example.com', 80, 465, 500, 500),
      CardLine('서울특별시 가상구 예시로 123, 5층', 80, 505, 700, 540),
    ];
    await t.pumpWidget(_app(CardScreen(jpg: jpg!, lines: lines)));
    await _settle(t);
    await _shot(t, 'shot4.png');
  });

  // 1. 보관함(문서 목록)
  testWidgets('shot1 library', (t) async {
    _phone(t);
    final base = DateTime(2026, 11, 28, 9, 30);
    final art = await t.runAsync(() async => {
          'book': await bookPage(),
          'book2': await bookPage(title: '제5장  강가의 주막', no: 112, paper: const Color(0xFFF3EFE2)),
          'receipt': await receipt(),
          'card': await namecardThumb(),
          'minutes': await bookPage(title: '독서 모임 11월 기록', no: 1, paper: const Color(0xFFFFFFFF)),
          'note': await bookPage(title: '여행 준비 목록', no: 2, paper: const Color(0xFFFFF9DB)),
        });
    final docs = <(String, String, int, String, String?, List<String>)>[
      ('d1', '바람이 부는 언덕', 24, 'book', '책', ['독서']),
      ('d2', '가나다 마트 영수증', 1, 'receipt', '영수증', ['생활']),
      ('d3', '명함 홍길동', 1, 'card', null, ['명함']),
      ('d4', '독서 모임 기록', 6, 'minutes', '책', ['독서']),
      ('d5', '여행 준비 목록', 2, 'note', null, []),
      ('d6', '강가의 주막', 12, 'book2', '책', ['독서']),
    ];
    for (var i = 0; i < docs.length; i++) {
      final (id, name, pages, key, folder, tags) = docs[i];
      final d = Directory('${_appDir.path}/docs/$id')..createSync(recursive: true);
      File('${d.path}/doc.json').writeAsStringSync(jsonEncode({
        'id': id,
        'name': name,
        'created': base.subtract(Duration(days: i + 1)).toIso8601String(),
        'updated': base.subtract(Duration(days: i)).toIso8601String(),
        if (folder != null) 'folder': folder,
        'tags': tags,
        'pages': [
          for (var p = 0; p < pages; p++) {'ocr': [{'t': '샘플 글자'}]}
        ],
      }));
      File('${d.path}/thumb.jpg').writeAsBytesSync(art![key]!);
    }
    writeMarker(_appDir.path, 'screenshot'); // 첫 실행 보호 복사 창이 뜨지 않게
    await t.pumpWidget(_app(const LibraryScreen()));
    await _settle(t, rounds: 120, ms: 30);
    await _shot(t, 'shot1.png');
  });

  // 2. 편집 화면
  testWidgets('shot2 editor', (t) async {
    _phone(t);
    final art = await t.runAsync(() async => (await bookPage(), await deskPhoto()));
    final (flat, (photo, corners)) = (art!.$1, art.$2);
    final shape = PageShape.quad(corners, false);
    final page = ScanPage(det: Detection(photo, 1500, 2000, shape, true), shape: shape, part: 0, flat: flat);
    await t.pumpWidget(_app(EditorScreen(pages: [page])));
    await _settle(t, rounds: 6);
    await _shot(t, 'shot2.png');
  });

  // 3. 자르기 화면(윤곽 점)
  testWidgets('shot3 crop', (t) async {
    _phone(t);
    final art = await t.runAsync(() => deskPhoto());
    final shape = PageShape.quad(art!.$2, false);
    await t.pumpWidget(_app(CropScreen(detection: Detection(art.$1, 1500, 2000, shape, true))));
    await _settle(t, rounds: 6);
    await _shot(t, 'shot3.png');
  });

  // 5. 지우개 화면: 영수증의 낙서를 붓으로 칠해 고른 모습
  testWidgets('shot5 erase', (t) async {
    _phone(t);
    final jpg = await t.runAsync(() => receipt(scribble: true));
    await t.pumpWidget(_app(Builder(builder: (c) {
      WidgetsBinding.instance.addPostFrameCallback((_) => openEraseScreen(c, jpg!));
      return const Scaffold();
    })));
    await _settle(t, rounds: 6);
    // 낙서 위를 붓으로 칠한다 (화면 좌표는 dp)
    final g = await t.startGesture(const Offset(108, 178));
    for (final y in [178.0, 190.0, 202.0, 214.0, 226.0]) {
      await g.moveTo(Offset(108, y));
      await g.moveTo(Offset(230, y));
      await g.moveTo(Offset(108, y + 6));
    }
    await g.up();
    await _settle(t, rounds: 4);
    await _shot(t, 'shot5.png');
  });

  // 6. 번역 언어 목록(받음 / 받는 중 / 안 받음)
  testWidgets('shot6 translate models', (t) async {
    _phone(t);
    const have = {'en', 'ko', 'ja', 'zh'};
    final pending = Completer<Object?>();
    _mock({
      'google_mlkit_on_device_translator': (c) async {
        final a = Map<String, dynamic>.from(c.arguments as Map);
        switch (a['task']) {
          case 'check':
            return have.contains(a['model']);
          case 'download':
            return pending.future; // 받는 중으로 멈춰 둔다
        }
        return 'success';
      },
    });
    await t.pumpWidget(_app(const TranslateModelsScreen()));
    await _settle(t, rounds: 3);
    // 안 받은 첫 언어의 '받기' → 안내 창의 '받기' → 받는 중
    await t.tap(find.widgetWithText(FilledButton, '받기').first);
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.descendant(of: find.byType(AlertDialog), matching: find.widgetWithText(FilledButton, '받기')));
    await _settle(t, rounds: 2);
    await _shot(t, 'shot6.png');
  });
}
