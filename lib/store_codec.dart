// 문서 저장 형식(doc.json)의 순수 부분. Flutter·OpenCV·파일·플랫폼 채널에 기대지 않아서 PC에서 `dart test`로 시험한다.
// (dart:convert 만 쓴다. 좌표는 dart:ui 의 Offset/Rect 대신 아래 간단한 값 묶음을 쓴다.)
//
// 여기 있는 함수는 storage.dart 의 Store 가 쓰는 JSON 변환과 '남길 파일' 계산이다.
// 같은 입력이면 예전 Store 코드와 같은 JSON(키 순서까지)과 같은 파일 목록을 낸다.
import 'dart:convert';

/// 좌표 한 점.
typedef Pt = (double, double);

/// 사각형 (왼쪽, 위, 너비, 높이).
typedef Box = (double, double, double, double);

const Pt kZeroPt = (0.0, 0.0);

/// 문서의 글자 인식 언어 기본값 (한국어+영어). 기본값이면 doc.json 에 적지 않는다.
const String kOcrLangDefault = 'ko';

/// 글자 인식 언어 코드. 'ko' | 'zh' | 'ja' | 'hi'. 모르는 값은 기본값으로 읽는다.
String ocrLangFromJson(Object? v) => (v is String && const {'ko', 'zh', 'ja', 'hi'}.contains(v)) ? v : kOcrLangDefault;

/// 페이지 윤곽 (PageShape 의 저장용 값).
class ShapeData {
  ShapeData(this.top, this.bottom, this.spread, {this.leftBow = kZeroPt, this.rightBow = kZeroPt});

  final List<Pt> top;
  final List<Pt> bottom;
  final bool spread;
  final Pt leftBow;
  final Pt rightBow;

  ShapeData scaled(double s) => ShapeData(
        [for (final p in top) (p.$1 * s, p.$2 * s)],
        [for (final p in bottom) (p.$1 * s, p.$2 * s)],
        spread,
        leftBow: leftBow == kZeroPt ? kZeroPt : (leftBow.$1 * s, leftBow.$2 * s),
        rightBow: rightBow == kZeroPt ? kZeroPt : (rightBow.$1 * s, rightBow.$2 * s),
      );
}

class StampData {
  StampData(this.rect, this.turns);
  final Box rect;
  final int turns;
}

/// 주석 하나의 저장용 값 (선 또는 글자 상자). 글자 상자의 그림은 `ann_<페이지id>_<n>.png` 파일에 따로 있다.
class AnnotationData {
  AnnotationData.stroke({required this.kind, required this.color, required this.width, required this.pts})
      : rect = null,
        turns = 0;

  AnnotationData.text({required Box this.rect, required this.turns})
      : kind = 'txt',
        color = 0,
        width = 0,
        pts = const [];

  /// 'pen' | 'hl' | 'txt'
  final String kind;
  final int color;
  final double width;
  final List<Pt> pts;
  final Box? rect;
  final int turns;

  bool get isText => kind == 'txt';
}

class OcrLineData {
  OcrLineData(this.text, this.box);
  final String text;
  final Box box;
}

/// 페이지 한 장의 저장용 값. 이미지 바이트는 들어 있지 않다.
class PageData {
  PageData({
    required this.id,
    required this.src,
    required this.w,
    required this.h,
    required this.detShape,
    required this.shape,
    required this.part,
    required this.mode,
    required this.turns,
    this.strength = 1,
    this.cleaned = false,
    this.stamps = const [],
    this.annotations = const [],
    this.ocr,
    this.hasMask = false,
    this.memo = '',
  });

  final String id;

  /// 원본 사진 번호 (`src_<src>.jpg`)
  final String src;
  final int w;
  final int h;
  final ShapeData detShape;
  final ShapeData shape;
  final int part;

  /// ScanMode 이름
  final String mode;
  final int turns;
  final double strength;
  final bool cleaned;
  final List<StampData> stamps;

  /// 손글씨·형광펜·글자 상자 (없으면 빈 목록, doc.json 에는 있을 때만 적힌다)
  final List<AnnotationData> annotations;

  /// null 이면 글자 인식을 하지 않은 것
  final List<OcrLineData>? ocr;

  /// 배경 제거 마스크 파일이 있는지. doc.json 에는 적히지 않고, 남길 파일 계산에만 쓴다.
  final bool hasMask;

  /// 페이지 메모 (없으면 빈 글자, doc.json 에는 있을 때만 적힌다)
  final String memo;

  PageData copyWith({int? w, int? h, ShapeData? detShape, ShapeData? shape}) => PageData(
        id: id,
        src: src,
        w: w ?? this.w,
        h: h ?? this.h,
        detShape: detShape ?? this.detShape,
        shape: shape ?? this.shape,
        part: part,
        mode: mode,
        turns: turns,
        strength: strength,
        cleaned: cleaned,
        stamps: stamps,
        annotations: annotations,
        ocr: ocr,
        hasMask: hasMask,
        memo: memo,
      );
}

/// 문서 하나의 저장용 값.
class DocData {
  DocData({
    required this.id,
    required this.name,
    required this.created,
    required this.updated,
    this.folder,
    this.pages = const [],
    this.tags = const [],
    this.memo = '',
    this.ocrLang = kOcrLangDefault,
    this.locked = false,
  });

  final String id;
  final String name;
  final DateTime created;
  final DateTime updated;
  final String? folder;
  final List<PageData> pages;

  /// 비밀폴더 문서인지 (true 일 때만 doc.json 에 적힌다)
  final bool locked;

  /// 글자 인식 언어 코드 (기본값이면 doc.json 에는 적히지 않는다)
  final String ocrLang;

  /// 태그 (없으면 빈 목록, doc.json 에는 있을 때만 적힌다)
  final List<String> tags;

  /// 문서 메모 (없으면 빈 글자, doc.json 에는 있을 때만 적힌다)
  final String memo;

  DocData copyWith(
          {String? name,
          DateTime? updated,
          List<PageData>? pages,
          String? folder,
          bool clearFolder = false,
          List<String>? tags,
          String? memo,
          String? ocrLang,
          bool? locked}) =>
      DocData(
        id: id,
        name: name ?? this.name,
        created: created,
        updated: updated ?? this.updated,
        folder: clearFolder ? null : (folder ?? this.folder),
        pages: pages ?? this.pages,
        tags: tags ?? this.tags,
        memo: memo ?? this.memo,
        ocrLang: ocrLang ?? this.ocrLang,
        locked: locked ?? this.locked,
      );
}

/// 보관함 목록용: 페이지를 읽지 않고 얻는 정보.
class DocHeader {
  DocHeader(this.id, this.name, this.created, this.updated, this.folder, this.pageCount,
      {this.tags = const [], this.memo = '', this.ocrLang = kOcrLangDefault, this.ocrTexts = const [], this.pageMemos = const [], this.locked = false});
  final String id;
  final String name;
  final DateTime created;
  final DateTime updated;
  final String? folder;
  final int pageCount;
  final List<String> tags;
  final String memo;
  final String ocrLang;

  /// 비밀폴더 문서인지
  final bool locked;

  /// 검색용: 페이지마다 OCR 글자 한 덩어리 (null 이면 글자 인식을 안 한 페이지). doc.json 에 따로 적지 않고 읽을 때 만든다.
  final List<String?> ocrTexts;

  /// 검색용: 페이지마다 메모 (없으면 빈 글자)
  final List<String> pageMemos;

  /// 글자 인식이 안 된 페이지 수
  int get ocrMissing => ocrTexts.where((t) => t == null).length;
}

DocHeader docHeaderFromJson(Map<String, dynamic> j) {
  final pages = (j['pages'] as List);
  final texts = <String?>[];
  final memos = <String>[];
  for (final p in pages) {
    final pj = p as Map<String, dynamic>;
    final o = pj['ocr'] as List?;
    texts.add(o == null ? null : [for (final l in o) l['t'] as String].join(' '));
    memos.add((pj['memo'] as String?) ?? '');
  }
  return DocHeader(
    j['id'],
    j['name'],
    DateTime.parse(j['created']),
    DateTime.parse(j['updated']),
    j['folder'],
    pages.length,
    tags: tagsFromJson(j['tags']),
    memo: (j['memo'] as String?) ?? '',
    ocrLang: ocrLangFromJson(j['ocrLang']),
    ocrTexts: texts,
    pageMemos: memos,
    locked: j['locked'] == true,
  );
}

List<String> tagsFromJson(Object? v) => v == null ? const [] : [for (final t in v as List) t as String];

// ── 문서 → JSON ──

Map<String, dynamic> shapeToJson(ShapeData s) => {
      'top': [for (final p in s.top) [p.$1, p.$2]],
      'bottom': [for (final p in s.bottom) [p.$1, p.$2]],
      'spread': s.spread,
      if (s.leftBow != kZeroPt) 'leftBow': [s.leftBow.$1, s.leftBow.$2],
      if (s.rightBow != kZeroPt) 'rightBow': [s.rightBow.$1, s.rightBow.$2],
    };

Map<String, dynamic> annotationToJson(AnnotationData a) => a.isText
    ? {'k': a.kind, 'l': a.rect!.$1, 't': a.rect!.$2, 'w': a.rect!.$3, 'h': a.rect!.$4, 'r': a.turns}
    : {
        'k': a.kind,
        'c': a.color,
        'w': a.width,
        'p': [for (final p in a.pts) [p.$1, p.$2]],
      };

Map<String, dynamic> pageToJson(PageData p) => {
      'id': p.id,
      'src': p.src,
      'w': p.w,
      'h': p.h,
      'detShape': shapeToJson(p.detShape),
      'shape': shapeToJson(p.shape),
      'part': p.part,
      'mode': p.mode,
      'turns': p.turns,
      'strength': p.strength,
      'cleaned': p.cleaned,
      'stamps': [
        for (final st in p.stamps)
          {'l': st.rect.$1, 't': st.rect.$2, 'w': st.rect.$3, 'h': st.rect.$4, 'r': st.turns},
      ],
      'ocr': p.ocr == null
          ? null
          : [
              for (final l in p.ocr!) {'t': l.text, 'b': [l.box.$1, l.box.$2, l.box.$3, l.box.$4]},
            ],
      if (p.annotations.isNotEmpty) 'annotations': [for (final a in p.annotations) annotationToJson(a)],
      if (p.memo.isNotEmpty) 'memo': p.memo,
    };

Map<String, dynamic> docToJson(DocData d) => {
      'id': d.id,
      'name': d.name,
      'created': d.created.toIso8601String(),
      'updated': d.updated.toIso8601String(),
      'folder': d.folder,
      if (d.tags.isNotEmpty) 'tags': d.tags,
      if (d.memo.isNotEmpty) 'memo': d.memo,
      if (d.ocrLang != kOcrLangDefault) 'ocrLang': d.ocrLang,
      if (d.locked) 'locked': true,
      'pages': [for (final p in d.pages) pageToJson(p)],
    };

String docToJsonString(DocData d) => jsonEncode(docToJson(d));

// ── JSON → 문서 ──

ShapeData shapeFromJson(Map<String, dynamic> j) {
  List<Pt> pts(String k) =>
      [for (final p in j[k] as List) ((p[0] as num).toDouble(), (p[1] as num).toDouble())];
  Pt bow(String k) {
    final v = j[k] as List?;
    return v == null ? kZeroPt : ((v[0] as num).toDouble(), (v[1] as num).toDouble());
  }

  return ShapeData(pts('top'), pts('bottom'), j['spread'], leftBow: bow('leftBow'), rightBow: bow('rightBow'));
}

AnnotationData annotationFromJson(Map<String, dynamic> j) {
  final k = j['k'] as String;
  if (k == 'txt') {
    return AnnotationData.text(
        rect: ((j['l'] as num).toDouble(), (j['t'] as num).toDouble(), (j['w'] as num).toDouble(),
            (j['h'] as num).toDouble()),
        turns: j['r'] as int);
  }
  return AnnotationData.stroke(
    kind: k,
    color: j['c'] as int,
    width: (j['w'] as num).toDouble(),
    pts: [for (final p in j['p'] as List) ((p[0] as num).toDouble(), (p[1] as num).toDouble())],
  );
}

/// [files] 는 문서 폴더에 있는 파일 이름들. 주어지면 배경 제거 마스크가 있는지 알아낸다.
PageData pageFromJson(Map<String, dynamic> pj, {Set<String>? files}) {
  final id = pj['id'] as String;
  return PageData(
    id: id,
    src: pj['src'] as String,
    w: pj['w'],
    h: pj['h'],
    detShape: shapeFromJson(pj['detShape']),
    shape: shapeFromJson(pj['shape']),
    part: pj['part'],
    mode: pj['mode'] as String,
    turns: pj['turns'],
    strength: (pj['strength'] as num?)?.toDouble() ?? 1,
    cleaned: pj['cleaned'] == true,
    stamps: [
      for (final sj in ((pj['stamps'] as List?) ?? const []))
        StampData((sj['l'].toDouble(), sj['t'].toDouble(), sj['w'].toDouble(), sj['h'].toDouble()), sj['r']),
    ],
    annotations: [
      for (final aj in ((pj['annotations'] as List?) ?? const [])) annotationFromJson(aj as Map<String, dynamic>),
    ],
    ocr: pj['ocr'] == null
        ? null
        : [
            for (final l in pj['ocr'] as List)
              OcrLineData(l['t'],
                  (l['b'][0].toDouble(), l['b'][1].toDouble(), l['b'][2].toDouble(), l['b'][3].toDouble())),
          ],
    hasMask: files != null && files.contains('mask_$id.png'),
    memo: (pj['memo'] as String?) ?? '',
  );
}

DocData docFromJson(Map<String, dynamic> j, {Set<String>? files}) => DocData(
      id: j['id'],
      name: j['name'],
      created: DateTime.parse(j['created']),
      updated: DateTime.parse(j['updated']),
      folder: j['folder'],
      pages: [for (final pj in (j['pages'] as List)) pageFromJson(pj as Map<String, dynamic>, files: files)],
      tags: tagsFromJson(j['tags']),
      memo: (j['memo'] as String?) ?? '',
      ocrLang: ocrLangFromJson(j['ocrLang']),
      locked: j['locked'] == true,
    );

// ── 파일 이름 ──

/// `.../src_<id>.jpg` 경로에서 `<id>`.
String srcIdOfPath(String path) {
  final name = path.split('/').last;
  return name.substring(4, name.length - 4);
}

String srcFileName(String srcId) => 'src_$srcId.jpg';
String flatFileName(String pageId) => 'flat_$pageId.jpg';
String pageFileName(String pageId) => 'page_$pageId.jpg';
String maskFileName(String pageId) => 'mask_$pageId.png';
String stampFileName(String pageId, int i) => 'stamp_${pageId}_$i.png';

/// 글자 상자 그림 (i 는 annotations 목록 안의 순서)
String annFileName(String pageId, int i) => 'ann_${pageId}_$i.png';

const String kDocJson = 'doc.json';
const String kThumbJpg = 'thumb.jpg';

/// 저장 뒤 문서 폴더에 남겨야 하는 파일 이름들. 이 밖의 파일은 저장 때 지워진다.
Set<String> keepFiles(DocData d) {
  final keep = <String>{kDocJson, kThumbJpg};
  for (final p in d.pages) {
    keep.addAll([srcFileName(p.src), flatFileName(p.id), pageFileName(p.id)]);
    for (var i = 0; i < p.stamps.length; i++) {
      keep.add(stampFileName(p.id, i));
    }
    for (var i = 0; i < p.annotations.length; i++) {
      if (p.annotations[i].isText) keep.add(annFileName(p.id, i));
    }
    if (p.hasMask) keep.add(maskFileName(p.id));
  }
  return keep;
}

// ── 직접 고치기 (폴더 이동, 원본 줄이기) ──

/// 폴더만 바꾼 문서 (null 이면 폴더에서 뺌).
DocData withFolder(DocData d, String? folder) => d.copyWith(folder: folder, clearFolder: folder == null);

/// 태그만 바꾼 문서. updated 는 그대로.
DocData withTags(DocData d, List<String> tags) => d.copyWith(tags: tags);

/// 비밀폴더 여부만 바꾼 문서. updated 는 그대로.
DocData withLocked(DocData d, bool locked) => d.copyWith(locked: locked);

/// 원본을 줄일 배율. 줄일 필요가 없으면(0.95 이상) 1.
double shrinkScale(int w, int h, int maxSide) {
  final s = maxSide / (w > h ? w : h);
  return s >= 0.95 ? 1 : s;
}

/// 원본 번호별 배율 [scales] 를 문서의 크기와 윤곽에 적용한다. 배율이 1이거나 없는 원본의 페이지는 그대로.
DocData scaledDoc(DocData d, Map<String, double> scales) => d.copyWith(pages: [
      for (final p in d.pages)
        if ((scales[p.src] ?? 1) == 1)
          p
        else
          p.copyWith(
            w: (p.w * scales[p.src]!).round(),
            h: (p.h * scales[p.src]!).round(),
            detShape: p.detShape.scaled(scales[p.src]!),
            shape: p.shape.scaled(scales[p.src]!),
          ),
    ]);
