// 합성 견본 doc.json. storage.dart 의 _save 가 쓰는 형식(키 순서, 있을 때만 적는 키)을 손으로 따로 적었다.
// store_codec.dart 를 쓰지 않으므로, 코덱이 형식을 바꾸면 이 견본과 어긋나서 잡힌다.
import 'dart:convert';

typedef J = Map<String, dynamic>;

J rawShape(List<List<double>> top, List<List<double>> bottom, bool spread,
    {List<double>? leftBow, List<double>? rightBow}) =>
    {
      'top': top,
      'bottom': bottom,
      'spread': spread,
      if (leftBow != null) 'leftBow': leftBow,
      if (rightBow != null) 'rightBow': rightBow,
    };

J box4(double x) => rawShape([[x, 10.5], [x + 100, 12.25]], [[x, 200], [x + 100, 198.75]], false);

/// _save 가 만드는 페이지 JSON. [old] 가 true 면 옛 버전 문서처럼 나중에 생긴 키를 뺀다.
J rawPage(String id, String src,
    {J? detShape,
    J? shape,
    int part = 0,
    String mode = 'color',
    int turns = 0,
    double strength = 1,
    bool cleaned = false,
    List<List<double>> stamps = const [],
    List<List<Object>>? ocr,
    List<J> annotations = const [],
    String memo = '',
    bool old = false}) {
  final m = <String, dynamic>{
    'id': id,
    'src': src,
    'w': 1200,
    'h': 1600,
    'detShape': detShape ?? box4(10),
    'shape': shape ?? box4(20),
    'part': part,
    'mode': mode,
    'turns': turns,
  };
  if (!old) {
    m['strength'] = strength;
    m['cleaned'] = cleaned;
    m['stamps'] = [
      for (final s in stamps) {'l': s[0], 't': s[1], 'w': s[2], 'h': s[3], 'r': s[4].toInt()},
    ];
    m['ocr'] = ocr == null
        ? null
        : [
            for (final l in ocr) {'t': l[0], 'b': l[1]},
          ];
    if (annotations.isNotEmpty) m['annotations'] = annotations;
    if (memo.isNotEmpty) m['memo'] = memo;
  }
  return m;
}

J rawDoc(String id, List<J> pages,
    {String name = '스캔 2026.11.01 09:00',
    String? folder,
    List<String> tags = const [],
    String memo = '',
    String? ocrLang,
    bool locked = false,
    bool old = false}) =>
    {
      'id': id,
      'name': name,
      'created': '2026-11-01T09:00:00.123456',
      'updated': '2026-11-02T10:30:15.000',
      'folder': folder,
      if (!old && tags.isNotEmpty) 'tags': tags,
      if (!old && memo.isNotEmpty) 'memo': memo,
      if (!old && ocrLang != null) 'ocrLang': ocrLang,
      if (!old && locked) 'locked': true,
      'pages': pages,
    };

class Sample {
  Sample(this.label, this.json, {this.maskIds = const {}, this.exactString = true});
  final String label;
  final J json;

  /// 배경 제거 마스크 파일이 폴더에 있는 페이지 id
  final Set<String> maskIds;

  /// 불러오기→저장 결과가 원본 문자열과 글자 하나까지 같아야 하는지 (옛 문서는 새 키가 붙으므로 false)
  final bool exactString;

  String get text => jsonEncode(json);

  /// 저장 뒤 폴더에 남아야 하는 파일. 코덱과 무관하게 따로 계산한다.
  Set<String> expectedKeep() {
    final k = <String>{'doc.json', 'thumb.jpg'};
    for (final p in json['pages'] as List) {
      final id = p['id'];
      k.addAll(['src_${p['src']}.jpg', 'flat_$id.jpg', 'page_$id.jpg']);
      final st = p['stamps'] as List?;
      for (var i = 0; i < (st?.length ?? 0); i++) {
        k.add('stamp_${id}_$i.png');
      }
      final an = p['annotations'] as List?;
      for (var i = 0; i < (an?.length ?? 0); i++) {
        if ((an![i] as J)['k'] == 'txt') k.add('ann_${id}_$i.png');
      }
      if (maskIds.contains(id)) k.add('mask_$id.png');
    }
    return k;
  }
}

/// 주석 JSON (store_codec 의 annotationToJson 과 따로 손으로 적었다)
J rawPen(int color, double width, List<List<double>> pts, {bool hl = false}) =>
    {'k': hl ? 'hl' : 'pen', 'c': color, 'w': width, 'p': pts};

J rawTxt(double l, double t, double w, double h, int r) => {'k': 'txt', 'l': l, 't': t, 'w': w, 'h': h, 'r': r};

/// 펜 + 글자 + 형광펜 + 글자 (글자 상자가 목록 순서 1, 3번째라서 파일 번호가 0부터가 아니다)
final annMix = <J>[
  rawPen(0xFF111111, 0.005, [[0.1, 0.2], [0.15, 0.25], [0.2, 0.2]]),
  rawTxt(0.25, 0.5, 0.3, 0.05, 0),
  rawPen(0xFFFFEE58, 0.022, [[0.3, 0.3], [0.7, 0.31]], hl: true),
  rawTxt(0.5, 0.75, 0.2, 0.1, 3),
];

final ocrA = [
  ['안녕하세요 테스트', [1.0, 2.0, 30.5, 10.0]],
  ['second LINE with "quotes" & <tags>', [1.5, 20.0, 99.0, 11.25]],
];

List<Sample> allSamples() {
  final spread = rawShape([[0, 0], [50, 1]], [[0, 90], [50, 91]], true);
  final bowShape = rawShape([[0, 0], [50, 1]], [[0, 90], [50, 91]], true,
      leftBow: [3.5, -2.25], rightBow: [-1.0, 4.0]);
  final detBow = rawShape([[1, 1], [51, 2]], [[1, 91], [51, 92]], true,
      leftBow: [7.0, 8.0], rightBow: [-5.0, 6.5]);
  return [
    Sample('한 장', rawDoc('d01', [rawPage('p01', 's01')])),
    Sample('양면 같은 src 두 페이지',
        rawDoc('d02', [rawPage('p02a', 's02', part: 0, shape: spread), rawPage('p02b', 's02', part: 1, shape: spread)])),
    Sample('mask', rawDoc('d03', [rawPage('p03', 's03', cleaned: true)]), maskIds: {'p03'}),
    Sample('서명 2개',
        rawDoc('d04', [rawPage('p04', 's04', stamps: [[10, 20, 30, 40, 0], [5.5, 6.5, 70, 80, 3]])])),
    Sample('bow', rawDoc('d05', [rawPage('p05', 's05', shape: bowShape, detShape: bowShape)])),
    Sample('OCR 있음', rawDoc('d06', [rawPage('p06', 's06', ocr: ocrA)])),
    Sample('OCR 없음', rawDoc('d07', [rawPage('p07', 's07')])),
    Sample('OCR 섞임',
        rawDoc('d08', [rawPage('p08a', 's08a', ocr: ocrA), rawPage('p08b', 's08b'), rawPage('p08c', 's08c', ocr: [])])),
    Sample('폴더 있음', rawDoc('d09', [rawPage('p09', 's09')], folder: '영수증/2026')),
    Sample('폴더 없음', rawDoc('d10', [rawPage('p10', 's10')], folder: null)),
    Sample('페이지 0장', rawDoc('d11', const [])),
    Sample(
        '전부 섞음',
        rawDoc(
            'd12',
            [
              rawPage('p12a', 's12', part: 0, shape: bowShape, detShape: detBow, mode: 'gray', turns: 1,
                  strength: 0.65, cleaned: true, stamps: [[1, 2, 3, 4, 2]], ocr: ocrA, annotations: annMix, memo: '첫 장 메모\n둘째 줄'),
              rawPage('p12b', 's12', part: 1, shape: bowShape, detShape: detBow, mode: 'bw', turns: 3, strength: 1.5),
              rawPage('p12c', 's12c', ocr: []),
            ],
            folder: '업무',
            tags: ['세금', 'Receipt', '2026'],
            memo: '문서 메모 한 줄',
            ocrLang: 'ja',
            locked: true),
        maskIds: {'p12a', 'p12c'}),
    Sample('잠긴 문서', rawDoc('d32', [rawPage('p32', 's32', ocr: ocrA)], locked: true)),
    Sample('잠긴 문서+폴더+태그', rawDoc('d33', [rawPage('p33', 's33')], folder: '비밀', tags: ['a'], locked: true)),
    Sample('OCR 언어 중국어', rawDoc('d30', [rawPage('p30', 's30', ocr: ocrA)], ocrLang: 'zh')),
    Sample('OCR 언어 데바나가리', rawDoc('d31', [rawPage('p31', 's31')], ocrLang: 'hi')),
    Sample(
        '옛 문서(bow 등 키 없음)',
        rawDoc('d13', [rawPage('p13', 's13', old: true), rawPage('p13b', 's13', old: true, part: 1)], old: true),
        exactString: false),
    Sample('태그', rawDoc('d14', [rawPage('p14', 's14')], tags: ['a', '가나다', 'with space'])),
    Sample('문서 메모', rawDoc('d15', [rawPage('p15', 's15')], memo: '메모\n여러 줄 \ "따옴표" 😀')),
    Sample('페이지 메모', rawDoc('d16', [rawPage('p16a', 's16a', memo: '메모A'), rawPage('p16b', 's16b')])),
    Sample('태그+문서 메모+페이지 메모+OCR',
        rawDoc('d17', [rawPage('p17', 's17', memo: '페이지', ocr: ocrA)], tags: ['x'], memo: '문서')),
    Sample('주석 있음(여러 페이지)',
        rawDoc('d19', [
          rawPage('p19a', 's19', annotations: annMix, turns: 2),
          rawPage('p19b', 's19b', annotations: [rawPen(0xFFC62828, 0.0025, [[0.5, 0.5]])]),
          rawPage('p19c', 's19c'),
        ])),
    Sample('옛 문서 폴더 있음 한 장', rawDoc('d18', [rawPage('p18', 's18', old: true)], folder: 'F', old: true),
        exactString: false),
  ];
}
