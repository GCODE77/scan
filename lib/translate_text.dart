// 번역 앞뒤 처리의 순수 부분. OCR 줄을 문장·문단으로 묶고, 번역 한 번에 보낼 크기로 나눈다.
// Flutter·OpenCV 에 기대지 않는다 (PC에서 `dart test`로 시험).
import 'dart:convert';

/// OCR 줄 하나: 글자와 페이지 안 위치(위 아래 왼쪽 오른쪽, 같은 단위면 무엇이든 된다).
class TLine {
  const TLine(this.text, {this.top = 0, this.bottom = 0, this.left = 0, this.right = 0});

  final String text;
  final double top;
  final double bottom;
  final double left;
  final double right;

  double get height => bottom - top;
  bool get hasBox => bottom > top;
}

const _enders = '.!?。！？…”"\')）」』';

bool _endsSentence(String s) {
  final t = s.trimRight();
  if (t.isEmpty) return false;
  return _enders.contains(t[t.length - 1]);
}

/// 일본어 가나·한자·전각 (한글은 띄어 쓰므로 제외)
bool _isCjk(int r) => (r >= 0x3040 && r <= 0x30FF) || (r >= 0x3400 && r <= 0x9FFF) || (r >= 0xFF00 && r <= 0xFFEF);

/// 앞 줄과 뒷 줄을 이을 때 사이에 넣을 글자. 줄 끝 하이픈은 붙이고, 일본어·중국어는 띄우지 않는다.
String _joiner(String prev, String next) {
  final p = prev.trimRight();
  final n = next.trimLeft();
  if (p.isEmpty || n.isEmpty) return '';
  if (RegExp(r'[A-Za-z]-$').hasMatch(p) && RegExp(r'^[a-z]').hasMatch(n)) return '\u0000'; // 하이픈 제거 표시
  if (_isCjk(p.runes.last) && _isCjk(n.runes.first)) return '';
  return ' ';
}

String _merge(String acc, String next) {
  final j = _joiner(acc, next);
  if (j == '\u0000') return acc.trimRight().substring(0, acc.trimRight().length - 1) + next.trimLeft();
  return acc.trimRight() + j + next.trimLeft();
}

double _median(List<double> v) {
  if (v.isEmpty) return 0;
  final s = [...v]..sort();
  return s[s.length ~/ 2];
}

/// OCR 줄을 문단으로 묶는다. 줄마다 번역하면 문장이 끊기므로 문장 단위로 이어 붙인다.
/// 위치가 있으면 줄 사이 간격·들여쓰기·짧은 마지막 줄로 문단을 나누고,
/// 위치가 없으면(모두 0) 빈 줄과 마침표로 나눈다.
List<String> groupLines(List<TLine> lines) {
  final src = [for (final l in lines) if (l.text.trim().isNotEmpty) l];
  if (src.isEmpty) return [];
  final withBox = src.every((l) => l.hasBox);
  final medH = withBox ? _median([for (final l in src) l.height]) : 0.0;
  final maxRight = withBox ? src.map((l) => l.right).reduce((a, b) => a > b ? a : b) : 0.0;
  final minLeft = withBox ? src.map((l) => l.left).reduce((a, b) => a < b ? a : b) : 0.0;

  final out = <String>[];
  var cur = '';
  TLine? prev;
  for (final l in src) {
    final text = l.text.trim();
    if (prev == null) {
      cur = text;
    } else {
      var brk = false;
      if (withBox) {
        final gap = l.top - prev.bottom;
        if (gap > 0.7 * medH) brk = true;
        final indented = l.left - minLeft > 1.5 * medH;
        final prevShort = (maxRight - prev.right) > 4 * medH;
        if (_endsSentence(prev.text) && (indented || prevShort)) brk = true;
        if (!_endsSentence(prev.text) && prevShort && indented) brk = true;
      } else {
        // 위치가 없으면 목록 표시(번호·점)로 시작하는 줄과, 마침표로 끝난 뒤의 줄을 새 문단으로
        if (RegExp(r'^([-*•·▪]|\d+[.)])\s').hasMatch(text)) brk = true;
        if (_endsSentence(prev.text) && RegExp(r'^[A-Z가-힣0-9]').hasMatch(text) && prev.text.trim().length < 40) brk = true;
      }
      if (brk) {
        out.add(cur);
        cur = text;
      } else {
        cur = _merge(cur, text);
      }
    }
    prev = l;
  }
  out.add(cur);
  return out;
}

/// 글자만 있을 때(빈 줄이 문단 경계): 줄 목록으로 바꿔 [groupLines] 에 넘긴다.
List<String> groupText(String text) {
  final out = <String>[];
  for (final block in text.split(RegExp(r'\n\s*\n'))) {
    final lines = [for (final l in block.split('\n')) TLine(l)];
    out.addAll(groupLines(lines));
  }
  return out;
}

/// 문단을 문장 끝에서 잘라 [maxChars] 이하 조각으로. 문장 하나가 더 길면 공백에서, 그래도 길면 글자 수로 자른다.
List<String> splitForTranslate(String para, {int maxChars = 800}) {
  final t = para.trim();
  if (t.isEmpty) return [];
  if (t.length <= maxChars) return [t];
  final sentences = RegExp(r'''[^.!?。！？]+[.!?。！？]+["”')）」』]*\s*|[^.!?。！？]+$''').allMatches(t).map((m) => m.group(0)!).toList();
  final out = <String>[];
  var cur = '';
  void flush() {
    if (cur.trim().isNotEmpty) out.add(cur.trim());
    cur = '';
  }

  for (final s in sentences) {
    if (s.length > maxChars) {
      flush();
      var rest = s;
      while (rest.length > maxChars) {
        var cut = rest.lastIndexOf(' ', maxChars);
        if (cut < maxChars ~/ 2) cut = maxChars;
        out.add(rest.substring(0, cut).trim());
        rest = rest.substring(cut);
      }
      cur = rest;
    } else if (cur.length + s.length > maxChars) {
      flush();
      cur = s;
    } else {
      cur += s;
    }
  }
  flush();
  return out;
}

/// 번역 결과를 문단 단위로 다시 합친다 (조각은 한 문단으로, 문단 사이는 빈 줄).
String joinParagraphs(List<String> paras) => paras.where((p) => p.trim().isNotEmpty).join('\n\n');

/// 번역 화면에서 마지막으로 고른 언어. 앱 지원 폴더의 작은 json 한 쌍 (문서 저장 구조와 무관).
class TranslatePrefs {
  const TranslatePrefs({this.source, this.target = 'ko'});

  /// null 이면 문서의 글자 인식 언어에서 정한다
  final String? source;
  final String target;

  String toJson() => jsonEncode({'source': source, 'target': target});

  static TranslatePrefs fromJson(String? s) {
    try {
      final m = jsonDecode(s ?? '');
      if (m is Map) {
        final src = m['source'];
        final tgt = m['target'];
        return TranslatePrefs(source: src is String && src.isNotEmpty ? src : null, target: tgt is String && tgt.isNotEmpty ? tgt : 'ko');
      }
    } catch (_) {}
    return const TranslatePrefs();
  }
}

/// 원문·번역을 한 파일 글자로 (TXT 저장용). [both] 면 문단마다 원문 다음 번역.
String buildTranslationTxt(List<String> source, List<String> translated, {bool both = false}) {
  if (!both) return joinParagraphs(translated);
  final b = <String>[];
  for (var i = 0; i < source.length; i++) {
    b.add(source[i]);
    if (i < translated.length && translated[i].trim().isNotEmpty) b.add(translated[i]);
  }
  return b.join('\n\n');
}

// ---- 번역 언어 이름·정렬·오류 안내 (순수) ----

/// ML Kit 번역이 지원하는 언어의 한국어 이름. 키는 TranslateLanguage 열거 이름.
const kLangLabels = <String, String>{
  'afrikaans': '아프리칸스어',
  'albanian': '알바니아어',
  'arabic': '아랍어',
  'belarusian': '벨라루스어',
  'bengali': '벵골어',
  'bulgarian': '불가리아어',
  'catalan': '카탈루냐어',
  'chinese': '중국어',
  'croatian': '크로아티아어',
  'czech': '체코어',
  'danish': '덴마크어',
  'dutch': '네덜란드어',
  'english': '영어',
  'esperanto': '에스페란토어',
  'estonian': '에스토니아어',
  'finnish': '핀란드어',
  'french': '프랑스어',
  'galician': '갈리시아어',
  'georgian': '조지아어',
  'german': '독일어',
  'greek': '그리스어',
  'gujarati': '구자라트어',
  'haitian': '아이티크리올어',
  'hebrew': '히브리어',
  'hindi': '힌디어',
  'hungarian': '헝가리어',
  'icelandic': '아이슬란드어',
  'indonesian': '인도네시아어',
  'irish': '아일랜드어',
  'italian': '이탈리아어',
  'japanese': '일본어',
  'kannada': '칸나다어',
  'korean': '한국어',
  'latvian': '라트비아어',
  'lithuanian': '리투아니아어',
  'macedonian': '마케도니아어',
  'malay': '말레이어',
  'maltese': '몰타어',
  'marathi': '마라티어',
  'norwegian': '노르웨이어',
  'persian': '페르시아어',
  'polish': '폴란드어',
  'portuguese': '포르투갈어',
  'romanian': '루마니아어',
  'russian': '러시아어',
  'slovak': '슬로바키아어',
  'slovenian': '슬로베니아어',
  'spanish': '스페인어',
  'swahili': '스와힐리어',
  'swedish': '스웨덴어',
  'tagalog': '타갈로그어',
  'tamil': '타밀어',
  'telugu': '텔루구어',
  'thai': '태국어',
  'turkish': '튀르키예어',
  'ukrainian': '우크라이나어',
  'urdu': '우르두어',
  'vietnamese': '베트남어',
  'welsh': '웨일스어',
};

/// 목록 위쪽에 먼저 보이는 자주 쓰는 언어 (이 순서대로)
const kCommonLangNames = [
  'korean',
  'english',
  'japanese',
  'chinese',
  'vietnamese',
  'thai',
  'indonesian',
  'spanish',
  'french',
  'german',
  'russian',
];

/// 한국어 이름. 표에 없으면 열거 이름을 그대로.
String langLabel(String name) => kLangLabels[name] ?? name;

/// 자주 쓰는 언어를 정해진 순서로 앞에, 나머지는 한국어 이름 가나다순으로.
List<String> sortLangNames(Iterable<String> names) {
  final set = names.toSet();
  final common = [for (final n in kCommonLangNames) if (set.contains(n)) n];
  final rest = [for (final n in set) if (!kCommonLangNames.contains(n)) n]
    ..sort((a, b) {
      final c = langLabel(a).compareTo(langLabel(b));
      return c != 0 ? c : a.compareTo(b);
    });
  return [...common, ...rest];
}

/// 모델 받기·지우기 실패 종류
enum TransFail { network, storage, other }

/// 예외 글자에서 실패 종류를 짐작한다 (코드는 사용자에게 보이지 않는다).
TransFail classifyTransError(Object e) {
  final s = e.toString().toLowerCase();
  if (RegExp(r'space|storage|enospc|disk|quota|no_space').hasMatch(s)) return TransFail.storage;
  if (RegExp(r'network|unknownhost|unknown host|timeout|timed out|connect|internet|offline|unreachable|socket|ssl|dns').hasMatch(s)) {
    return TransFail.network;
  }
  return TransFail.other;
}

String transFailMessage(TransFail f) => switch (f) {
      TransFail.network => '인터넷에 연결되어 있지 않거나 연결이 불안정합니다. 연결을 확인한 뒤 다시 시도해 주세요',
      TransFail.storage => '저장 공간이 부족합니다. 공간을 비운 뒤 다시 시도해 주세요',
      TransFail.other => '모델을 받지 못했습니다. 잠시 뒤 다시 시도해 주세요',
    };

/// 모델 한 개의 대략 크기(MB)
const kModelMb = 30;

/// 받은 언어 수 안내 글
String modelSummary(int have, int total) =>
    have == 0 ? '받은 언어 없음 (전체 $total개 중)' : '받은 언어 $have개 · 약 ${have * kModelMb}MB 사용 (전체 $total개 중)';
