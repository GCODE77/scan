/// 명함 OCR 줄을 연락처 칸으로 나누는 순수 Dart 로직 (Flutter 의존 없음, PC 에서 시험).
///
/// 입력은 줄 글자와 상자(픽셀). 출력은 [CardItem] 목록: 한 줄이 여러 조각(예: 'T 02-.. F 02-..')이면
/// 조각마다 하나, 조각마다 칸([CardField])이 하나. 화면은 이 목록을 보여 주고, 사용자가 조각의 칸을 바꾼다.
library;

import 'dart:math' as math;

/// OCR 줄 하나. 상자는 페이지 이미지 픽셀 좌표.
class CardLine {
  const CardLine(this.text, this.left, this.top, this.right, this.bottom);

  final String text;
  final double left, top, right, bottom;

  double get width => right - left;
  double get height => bottom - top;
  double get cy => (top + bottom) / 2;

  /// 글자 크기 추정: 줄 상자 높이(세로로 누운 줄은 폭).
  double get size => height > width * 1.5 ? width : height;
}

enum CardField { name, company, dept, title, mobile, phone, fax, email, address, web, other }

const cardFieldLabels = <CardField, String>{
  CardField.name: '이름',
  CardField.company: '회사',
  CardField.dept: '부서',
  CardField.title: '직책',
  CardField.mobile: '휴대폰',
  CardField.phone: '전화',
  CardField.fax: '팩스',
  CardField.email: '메일',
  CardField.address: '주소',
  CardField.web: '웹',
  CardField.other: '넣지 않음',
};

/// 한 줄에서 갈라낸 조각 하나.
class CardItem {
  CardItem(this.line, this.raw, this.field, {this.phone});

  /// 입력 줄 번호
  final int line;

  /// 읽힌 그대로의 조각 글자
  final String raw;

  /// 전화번호로 읽히면 정규화된 번호 (다른 칸으로 옮겨도 번호 모양은 유지)
  final String? phone;
  CardField field;

  /// 칸에 들어갈 글자
  String get value => (isPhoneField(field) && phone != null) ? phone! : raw;
}

bool isPhoneField(CardField f) => f == CardField.mobile || f == CardField.phone || f == CardField.fax;

/// 칸별로 모은 값. 여러 개면 줄바꿈으로 이어 붙인다(전화·메일·웹), 글자 칸은 공백으로.
class CardData {
  CardData(this.values);

  final Map<CardField, String> values;

  String operator [](CardField f) => values[f] ?? '';
}

const _multiLine = {CardField.mobile, CardField.phone, CardField.fax, CardField.email, CardField.web};

/// 읽는 순서(위에서 아래, 같은 줄이면 왼쪽부터)로 정렬된 조각들에서 칸 값을 만든다.
String cardFieldText(CardField f, List<CardItem> items) {
  final vals = <String>[];
  for (final it in items) {
    if (it.field != f) continue;
    final v = it.value.trim();
    if (v.isNotEmpty && !vals.contains(v)) vals.add(v);
  }
  return vals.join(_multiLine.contains(f) ? '\n' : ' ');
}

CardData buildCardData(List<CardItem> items) => CardData({
      for (final f in CardField.values)
        if (f != CardField.other) f: cardFieldText(f, items),
    });

/// 줄 목록을 분류한다. 결과 조각은 읽는 순서.
List<CardItem> parseCard(List<CardLine> rawLines) => _Parser(rawLines).run();

// ───────────────────────── 전화번호 ─────────────────────────

String _fullToHalf(String s) {
  final b = StringBuffer();
  for (final r in s.runes) {
    if (r >= 0xFF01 && r <= 0xFF5E) {
      b.writeCharCode(r - 0xFEE0);
    } else if (r == 0x3000 || r == 0x00A0) {
      b.write(' ');
    } else if (r == 0x2013 || r == 0x2014 || r == 0x2212 || r == 0x2011) {
      b.write('-');
    } else {
      b.writeCharCode(r);
    }
  }
  return b.toString();
}

/// 한국 전화번호를 '010-1234-5678', '02-123-4567' 모양으로. 번호로 읽을 수 없으면 null.
/// +82 10 → 010, +82 2 → 02. 1588-1234 같은 대표번호도 받는다.
String? normalizeKrPhone(String raw) {
  final s = _fullToHalf(raw);
  final m = _phoneRe.firstMatch(s);
  if (m == null) return null;
  return _formatPhone(m);
}

bool isMobileNumber(String normalized) => RegExp(r'^01[016-9]').hasMatch(normalized);

String _formatPhone(RegExpMatch m) {
  final rep = m.namedGroup('rep');
  if (rep != null) return '$rep-${m.namedGroup('rl')}';
  final a1 = m.namedGroup('a1');
  final a = a1 != null ? '0$a1' : m.namedGroup('a2')!;
  return '$a-${m.namedGroup('m')}-${m.namedGroup('l')}';
}

const _phoneSrc = r'(?<![\d\-])(?:'
    r'(?:\+\s?82[\s\-.]*\(?0?\)?[\s\-.]*(?<a1>\d{1,2})|\(?(?<a2>02|0[13-6]\d|050\d|070|080)\)?)'
    r'[\s\-.)]*(?<m>\d{3,4})[\s\-.]*(?<l>\d{4})'
    r'|(?<rep>1[5-9]\d\d)-(?<rl>\d{4})'
    r')(?!\d)';
final _phoneRe = RegExp(_phoneSrc);

const _emailSrc = r'[A-Za-z0-9._%+\-]+@[A-Za-z0-9\-]+(?:\.[A-Za-z0-9\-]+)*\.[A-Za-z]{2,}';
const _urlSrc = r'(?:https?:\/\/|www\.)[^\s,;|]+'
    r'|[A-Za-z0-9][A-Za-z0-9\-]*(?:\.[A-Za-z0-9\-]+)*\.(?:com|co\.kr|kr|net|org|io|biz|info|or\.kr|ac\.kr|go\.kr|ne\.kr|me|tv)\b(?:\/[^\s,;|]*)?';
final _anchorRe = RegExp('(?<email>$_emailSrc)|(?<url>$_urlSrc)|(?<phone>$_phoneSrc)');

// ───────────────────────── 어휘 ─────────────────────────

const _faxLabels = {'f', 'fax', '팩스', '팩', 'facsimile', 'fx'};
const _mobileLabels = {'m', 'mobile', 'mob', 'cell', 'hp', '휴대폰', '핸드폰', '휴대전화', '핸폰', '모바일', 'c', 'cp', 'mp', '휴대'};
const _telLabels = {
  't', 'tel', 'telephone', 'phone', 'p', 'ph', '전화', '대표', '직통', '사무실', 'o', 'office', '직장', 'd', 'did', '대표전화', '본사', '유선', 'tell'
};
const _emailLabels = {'e', 'email', 'e-mail', 'mail', '메일', '이메일', 'em'};
const _webLabels = {'w', 'web', 'website', 'url', 'home', 'homepage', '홈페이지', '웹', 'site'};
const _addrLabels = {'주소', 'address', 'add', 'addr', 'a'};

final _bigTitleRe = RegExp(
    r'^(?:[가-힣A-Za-z0-9]{0,6}(?:팀장|부장|차장|과장|실장|본부장|소장|원장|센터장|지점장|지사장|파트장|그룹장|사장|이사장|위원장|처장|국장|단장|관장|총장|학장|반장|공장장|조장|점장|매장|부문장)'
    r'|대표이사|대표|부사장|전무이사|전무|상무이사|상무|이사|감사|대리|주임|사원|책임|선임|수석|연구원|연구위원|책임연구원|선임연구원|수석연구원|교수|부교수|조교수|변호사|회계사|세무사|법무사|변리사|의사|약사|간호사|매니저|컨설턴트|팀원|인턴|파트너|고문|회장|부회장|총괄|담당|전문위원|위원|기사|기술사|엔지니어|디자이너|개발자|대표변호사|대표세무사|대표이사사장|실무관|주무관|사무관|서기관|행정관|지배인|이사대우|부원장|원감|전임)$');
final _enTitleRe = RegExp(
    r'^(?:ceo|cto|cfo|coo|cmo|cio|president|vp|svp|evp|director|manager|engineer|senior|sr\.?|jr\.?|junior|researcher|professor|lawyer|attorney|consultant|head|chief|specialist|officer|partner|associate|principal|lead|representative|founder|co-founder|chairman|vice|assistant|general|executive|supervisor|designer|developer|analyst|architect|scientist|staff|of)$',
    caseSensitive: false);

final _strongCompanyRe = RegExp(
    r'\(주\)|㈜|주식회사|\(유\)|유한회사|\(사\)|\(재\)|재단법인|사단법인|\bInc\b\.?|\bCorp(?:oration)?\b\.?|Co\.?,?\s?Ltd\.?|\bLtd\b\.?|\bLLC\b|\bGmbH\b|\bCompany\b|\bCo\.(?=\s|$)',
    caseSensitive: false);
final _weakCompanyRe = RegExp(
    r'협회|연구소|연구원$|병원|의원|학교|대학교|대학|은행|증권|보험|건설|전자|산업|물산|제약|그룹|공사|공단|센터|법률사무소|법무법인|특허법인|회계법인|세무회계|세무법인|사무소|출판|미디어|방송|신문|통신|에너지|화학|철강|중공업|식품|상사|상호|\bGroup\b|\bHoldings?\b|\bTechnolog(?:y|ies)\b|\bSystems?\b|\bSolutions?\b|\bBank\b|\bHospital\b|\bUniversity\b|\bInstitute\b|\bLabs?\b|\bLaborator(?:y|ies)\b|\bStudio\b|\bPartners\b|\bAssociates\b|\bIndustries\b|\bElectronics\b|\bMotors\b',
    caseSensitive: false);

final _deptKoRe = RegExp(r'^[가-힣A-Za-z0-9&]{1,}(?:팀|부|실|과|본부|사업부|사업본부|그룹|파트|지점|지사|영업소|연구실|처|국|센터|랩)$');
final _deptEnRe = RegExp(
    r'\b(?:Dept\.?|Department|Division|Team|Sales|Marketing|Engineering|Research|Development|R&D|HR|Finance|Planning|Operations|Purchasing|Procurement|Support|Quality|Production)\b',
    caseSensitive: false);

const _surname1 =
    '김이박최정강조윤장임한오서신권황안송류유홍전고문양손배백허남심노하곽성차주우구민나진지엄채원천방공현함변염여추도소석선설마길연위표명기반왕금옥육인맹제모탁국어은편용예경봉사부';
const _surname2 = ['남궁', '황보', '제갈', '사공', '선우', '서문', '독고', '동방', '어금', '망절', '소봉', '장곡', '사마'];
const _givenCommon =
    '민준서도예은하지우주현진수영원성호재희승유채윤아연소다건태규상동정철길기광종석훈범경미선혜숙순자란옥심환식중용인세찬빈솔나리림율온결담한슬별빛동혁웅욱엽찬균근남대덕문병보복사산삼상설송신실양연열오완요운위의이익일임작장조주창천초충치탁택판평포풍필학항해헌형화효';

/// 한국 이름·영문 이름 같은 정도 (0이면 이름 모양 아님).
double nameScore(String s) {
  var t = s.trim();
  if (RegExp(r'^(?:[가-힣]\s){1,3}[가-힣]$').hasMatch(t)) t = t.replaceAll(' ', '');
  if (RegExp(r'^[가-힣]{2,4}$').hasMatch(t)) {
    final two = t.length >= 3 && _surname2.contains(t.substring(0, 2));
    if (t.length == 4 && !two) return 0;
    if (!two && !_surname1.contains(t[0])) return 0;
    final given = t.substring(two ? 2 : 1);
    var common = 0;
    for (final c in given.split('')) {
      if (_givenCommon.contains(c)) common++;
    }
    final ratio = common / given.length;
    return 1.5 + 2.0 * ratio + (t.length == 3 ? .5 : 0);
  }
  if (RegExp(r"^[A-Z][A-Za-z\-']+(?:\s[A-Z][A-Za-z\-']+){1,2}$").hasMatch(t) ||
      RegExp(r"^[A-Z][A-Z\-']+(?:\s[A-Z][A-Z\-']+){1,2}$").hasMatch(t)) {
    return 3.0;
  }
  return 0;
}

// ───────────────────────── 주소 ─────────────────────────

final _provinceRe = RegExp(r'(?:서울|부산|대구|인천|광주|대전|울산|세종|경기|강원|충북|충남|전북|전남|경북|경남|제주)(?:특별시|광역시|특별자치시|특별자치도|도)?(?:\s|[가-힣])');
final _guRe = RegExp(r'[가-힣]{1,6}(?:시|군|구)\s*[가-힣0-9]');
final _roadRe = RegExp(r'[가-힣0-9]+(?:로|길|대로)\s*\d+(?:-\d+)?|\d+번길');
final _dongRe = RegExp(r'[가-힣0-9]+(?:동|읍|면|리|가)\s*\d+(?:-\d+)?');
final _floorRe = RegExp(r'\d+\s*층|\d+\s*호|\bB\d+\b');
final _addrEnRe = RegExp(
    r'(?:\bStreet\b|\bSt\.|\bRoad\b|\bRd\.|\bAvenue\b|\bAve\.|\bBlvd|\bFloor\b|\bFl\.|-gu\b|-ro\b|-dong\b|-daero\b|-gil\b|\bSeoul\b|\bKorea\b|\bGyeonggi\b|\bBusan\b|\bIncheon\b)',
    caseSensitive: false);
final _contRe = RegExp(r'\d+\s*(?:층|호)|(?:빌딩|타워|센터|프라자|플라자|스퀘어|아파트|오피스텔|상가|산업단지|단지|B동|[A-Z]동)|^\(.{1,15}(?:동|가|리|읍|면)\)');

bool _isAddress(String s) {
  final hasProvince = _provinceRe.hasMatch(s);
  final hasGu = _guRe.hasMatch(s);
  final hasRoad = _roadRe.hasMatch(s);
  final hasDong = _dongRe.hasMatch(s);
  final hasFloor = _floorRe.hasMatch(s);
  if (hasProvince && (hasGu || hasRoad || hasDong || RegExp(r'\d').hasMatch(s))) return true;
  if (hasRoad && (hasGu || hasDong || hasFloor || hasProvince || s.length > 8)) return true;
  if (hasGu && (hasDong || hasFloor)) return true;
  if (hasDong && hasFloor) return true;
  if (RegExp(r'^[\(\[]?(?:우|우편)?\s*\d{5}[\)\]]?\s*[가-힣]').hasMatch(s)) return true;
  if (_addrEnRe.hasMatch(s) && RegExp(r'\d').hasMatch(s)) return true;
  if (RegExp(r'(?:Republic of )?Korea\.?$', caseSensitive: false).hasMatch(s) && s.contains(',')) return true;
  return false;
}

// ───────────────────────── 줄 다듬기 (실제 OCR 모양) ─────────────────────────

/// 다듬은 줄 하나와 그것이 나온 입력 줄 번호.
class PreparedLine {
  PreparedLine(this.index, this.line);

  final int index;
  final CardLine line;
}

/// 번호처럼 보이는 구간 안의 O·o → 0, I·l → 1 (OCR 혼동). 진짜 숫자가 6개 이상인 구간만.
String fixDigitLookalikes(String s) {
  return s.replaceAllMapped(RegExp(r'(?<![A-Za-z])[0-9OoIl+()\-. ]{8,}(?![A-Za-z])'), (m) {
    final t = m[0]!;
    if (RegExp(r'\d').allMatches(t).length < 6) return t;
    return t.replaceAll(RegExp('[Oo]'), '0').replaceAll(RegExp('[Il]'), '1');
  });
}

final _allLabels = {..._faxLabels, ..._mobileLabels, ..._telLabels, ..._emailLabels, ..._webLabels, ..._addrLabels};

/// 꼬리표만 있는 줄('Tel', '휴대폰:')인가. 화면에서 '배정 안 됨'에 넣지 않는 데도 쓴다.
bool isCardLabelOnly(String text) => _labelOnly(text);

bool _labelOnly(String text) {
  final m = RegExp(r'^\s*([A-Za-z][A-Za-z.\-]*|[가-힣]+)\s*[.:)\]\-]*\s*$').firstMatch(text);
  if (m == null) return false;
  return _allLabels.contains(m.group(1)!.toLowerCase().replaceAll('.', ''));
}

bool _crossesPhone(String a, String b) {
  final sep = (a.trimRight().endsWith('-') || b.trimLeft().startsWith('-')) ? '' : ' ';
  final at = a.trimRight();
  final j = '$at$sep${b.trimLeft()}';
  // a 끝이 이미 완성된 번호면 잇지 않는다
  if (_phoneRe.allMatches(at).any((m) => m.end == at.length)) return false;
  return _phoneRe.allMatches(j).any((m) => m.start < at.length && m.end > at.length + sep.length);
}

bool _splitEmail(String a, String b) {
  final at = a.trimRight(), bt = b.trimLeft();
  if (bt.startsWith('@')) return RegExp(r'[A-Za-z0-9._%+\-]$').hasMatch(at);
  if (!RegExp(r'^[A-Za-z0-9\-]').hasMatch(bt) || !bt.contains('.') || bt.contains('@') || bt.toLowerCase().startsWith('www')) return false;
  // a 가 '아이디@' 또는 '아이디@도메인' 처럼 끝이 덜 된 메일
  return RegExp(r'[A-Za-z0-9._%+\-]+@(?:[A-Za-z0-9\-]+\.?)*$').hasMatch(at) && !RegExp('$_emailSrc\$').hasMatch(at);
}

/// ML Kit 줄을 분류 전에 다듬는다.
///  1. 블록(여러 줄을 한 상자로 합친 것)은 '\n' 으로 줄마다 나누고 상자를 위아래로 나눈다.
///  2. O/0, l/1 혼동을 번호 구간에서만 고친다.
///  3. 읽는 순서(위→아래, 같은 행은 왼쪽부터)로 정렬.
///  4. 꼬리표만 있는 줄('Tel', '휴대폰')은 다음 줄과 잇는다.
///  5. 두 줄로 쪼개진 번호('010-1234-' / '5678')와 메일('아이디@' / '도메인.co.kr')을 잇는다.
List<PreparedLine> prepareCardLines(List<CardLine> lines) {
  final out = <PreparedLine>[];
  for (var i = 0; i < lines.length; i++) {
    final l = lines[i];
    final parts = l.text.split(RegExp(r'\r?\n')).where((e) => e.trim().isNotEmpty).toList();
    if (parts.isEmpty) continue;
    final h = (l.bottom - l.top) / parts.length;
    for (var k = 0; k < parts.length; k++) {
      out.add(PreparedLine(i, CardLine(fixDigitLookalikes(parts[k]), l.left, l.top + h * k, l.right, l.top + h * (k + 1))));
    }
  }
  out.sort((a, b) {
    final la = a.line, lb = b.line;
    final tol = math.min(la.height, lb.height) * .5;
    if ((la.cy - lb.cy).abs() > tol) return la.cy.compareTo(lb.cy);
    return la.left.compareTo(lb.left);
  });
  final merged = <PreparedLine>[];
  var i = 0;
  while (i < out.length) {
    var cur = out[i];
    while (i + 1 < out.length) {
      final nx = out[i + 1];
      final a = cur.line.text, b = nx.line.text;
      String? joined;
      if (_labelOnly(a) && !_labelOnly(b)) {
        joined = '${a.trim()} ${b.trim()}';
      } else if (_crossesPhone(a, b)) {
        final sep = (a.trimRight().endsWith('-') || b.trimLeft().startsWith('-')) ? '' : ' ';
        joined = '${a.trimRight()}$sep${b.trimLeft()}';
      } else if (_splitEmail(a, b)) {
        joined = '${a.trimRight()}${b.trimLeft()}';
      }
      if (joined == null) break;
      // 값이 있는 쪽(뒤 줄) 상자를 쓰되 글자 크기는 둘 중 작은 쪽을 따른다
      final keep = _labelOnly(a) ? nx : cur;
      final bl = keep.line;
      cur = PreparedLine(keep.index, CardLine(joined, bl.left, bl.top, bl.right, bl.bottom));
      i++;
    }
    merged.add(cur);
    i++;
  }
  return merged;
}

// ───────────────────────── 분류 ─────────────────────────

class _Seg {
  _Seg(this.line, this.raw, this.field, {this.phone, this.kind = ''});

  final int line;
  final String raw;
  final String? phone;
  CardField field;
  String kind; // 'unknown' | 'weakCompany' | ''
  int order = 0;
  double size = 0;
  bool sameLineTitle = false;
}

class _Parser {
  _Parser(List<CardLine> lines) : _lines = lines;

  final List<CardLine> _lines;
  final _segs = <_Seg>[];

  static String _label(String word) => word.toLowerCase().replaceAll('.', '').replaceAll(RegExp(r'\s'), '');

  /// 'before' 글자의 끝에 붙은 꼬리표(T, Tel, 팩스...)를 찾는다. (칸 종류, 꼬리표를 뗀 글자)
  (String?, String) _trailingLabel(String before) {
    final trimmed = before.trimRight();
    if (RegExp(r'tel\s*[/&,]\s*fax\s*[.:)\]\-]*$', caseSensitive: false).hasMatch(trimmed)) {
      return ('phone', trimmed.replaceFirst(RegExp(r'tel\s*[/&,]\s*fax\s*[.:)\]\-]*$', caseSensitive: false), ''));
    }
    final m = RegExp(r'([A-Za-z][A-Za-z.\-]*|[가-힣]+)\s*[.:)\]\-]*$').firstMatch(trimmed);
    if (m == null) return (null, before);
    final lab = _label(m.group(1)!);
    String? kind;
    if (_faxLabels.contains(lab)) {
      kind = 'fax';
    } else if (_mobileLabels.contains(lab)) {
      kind = 'mobile';
    } else if (_telLabels.contains(lab)) {
      kind = 'phone';
    } else if (_emailLabels.contains(lab)) {
      kind = 'email';
    } else if (_webLabels.contains(lab)) {
      kind = 'web';
    } else if (_addrLabels.contains(lab)) {
      kind = 'address';
    }
    if (kind == null) return (null, before);
    // 한 글자 꼬리표(T, F, M...)는 앞이 공백이나 시작일 때만 (단어 끝 글자를 꼬리표로 오해하지 않게)
    final start = m.start;
    if (lab.length <= 2 && RegExp(r'^[a-z]+$').hasMatch(lab) && start > 0 && !RegExp(r'[\s|/,·(\[]').hasMatch(trimmed[start - 1])) {
      return (null, before);
    }
    return (kind, trimmed.substring(0, start));
  }

  List<_Seg> _splitLine(int idx, String text) {
    var s = _fullToHalf(text).trim();
    s = s.replaceAllMapped(RegExp(r'(\S)\s*@\s*(\S)'), (m) => '${m[1]}@${m[2]}');
    // 메일 도메인의 점 앞뒤 공백 (OCR): 'mirae . co . kr'
    s = s.replaceAllMapped(RegExp(r'@[A-Za-z0-9\-]+(?:\s*\.\s*[A-Za-z0-9\-]+)+'), (m) => m[0]!.replaceAll(RegExp(r'\s'), ''));
    // 'Email.kang@..', 'E-mail:kang@..' 처럼 꼬리표가 메일에 붙은 것을 떼어 놓는다
    s = s.replaceAllMapped(
        RegExp(r'(?<![A-Za-z])(?:e-?mail|mail|메일|이메일)\s*[:.]\s*(?=[A-Za-z0-9._%+\-]+@)', caseSensitive: false), (m) => 'E-mail ');
    final out = <_Seg>[];
    final matches = _anchorRe.allMatches(s).toList();
    var cursor = 0;
    var consumedSuffix = false;
    final gaps = <String>[];

    for (var i = 0; i < matches.length; i++) {
      final m = matches[i];
      var before = s.substring(cursor, m.start);
      if (consumedSuffix) {
        before = before.replaceFirst(RegExp(r'^\s*[\(\[]\s*[A-Za-z가-힣]+\s*[\)\]]'), '');
        consumedSuffix = false;
      }
      final (lab, rest) = _trailingLabel(before);
      gaps.add(lab == null ? before : rest);
      final raw = m[0]!;
      if (m.namedGroup('email') != null) {
        out.add(_Seg(idx, raw, CardField.email));
      } else if (m.namedGroup('url') != null) {
        out.add(_Seg(idx, raw.replaceFirst(RegExp(r'[.,;)]+$'), ''), CardField.web));
      } else {
        final norm = _formatPhone(m);
        var kind = lab;
        if (kind == null || kind == 'email' || kind == 'web' || kind == 'address') {
          // 꼬리표가 없으면 뒤의 (T) (F) 꼬리표를 본다
          final after = s.substring(m.end, i + 1 < matches.length ? matches[i + 1].start : s.length);
          final sm = RegExp(r'^\s*[\(\[]\s*([A-Za-z가-힣]+)\s*[\)\]]').firstMatch(after);
          kind = null;
          if (sm != null) {
            final l = _label(sm.group(1)!);
            if (_faxLabels.contains(l)) {
              kind = 'fax';
            } else if (_mobileLabels.contains(l)) {
              kind = 'mobile';
            } else if (_telLabels.contains(l)) {
              kind = 'phone';
            }
            if (kind != null) consumedSuffix = true;
          }
        }
        CardField f;
        if (kind == 'fax') {
          f = CardField.fax;
        } else if (isMobileNumber(norm)) {
          f = CardField.mobile;
        } else if (kind == 'mobile') {
          f = CardField.mobile;
        } else {
          f = CardField.phone;
        }
        out.add(_Seg(idx, raw, f, phone: norm));
      }
      cursor = m.end;
    }
    var tail = s.substring(cursor);
    if (consumedSuffix) tail = tail.replaceFirst(RegExp(r'^\s*[\(\[]\s*[A-Za-z가-힣]+\s*[\)\]]'), '');
    gaps.add(tail);

    // 앞뒤에 남은 글자(꼬리표 제외)를 글자 조각으로
    for (var g = 0; g < gaps.length; g++) {
      var t = gaps[g];
      // 맨 앞 '주소:' 같은 꼬리표
      var forcedAddress = false;
      final am = RegExp(r'^\s*(?:주소|Address|Addr\.?|Add\.?)\s*[:.]?\s*', caseSensitive: false).firstMatch(t);
      if (am != null) {
        forcedAddress = true;
        t = t.substring(am.end);
      }
      // 앞쪽에 남은 꼬리표들(E-mail: 등) 제거
      t = t.replaceAll(RegExp(r'^[\s|/,;:·•\-\.]+'), '');
      t = t.replaceAll(RegExp(r'[\s|/,;:·•\-]+$'), '');
      if (!RegExp(r'(?:Ltd|Inc|Co|Corp|Dept)\.$', caseSensitive: false).hasMatch(t)) t = t.replaceAll(RegExp(r'[\s.]+$'), '');
      t = t.replaceAll(RegExp(r'^(?:e-?mail|메일|이메일|web|website|url|homepage|홈페이지|tel|fax|phone|mobile|hp|h\.p)\s*[.:]?\s*$', caseSensitive: false), '');
      if (t.isEmpty) continue;
      final hangul = RegExp(r'[가-힣]').allMatches(t).length;
      final latin = RegExp(r'[A-Za-z]').allMatches(t).length;
      if (hangul < 2 && latin < 3 && !(hangul == 1 && t.length >= 2 && forcedAddress)) {
        // '대리' 같은 두 글자가 아닌 한 글자 조각, 잔 기호는 버린다
        if (!(hangul >= 1 && latin >= 1)) continue;
      }
      out.add(_Seg(idx, t, forcedAddress ? CardField.address : CardField.other, kind: forcedAddress ? '' : 'text'));
    }
    return out;
  }

  // 글자 조각을 더 갈라 분류한다. 이미 칸이 정해진 조각은 그대로.
  List<_Seg> _classifyText(_Seg seg) {
    final parts = seg.raw.split(RegExp(r'\s+[|/ㅣ·•]\s+|\s*[|ㅣ]\s*')).map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
    final out = <_Seg>[];
    for (final p in parts) {
      out.addAll(_classifyPart(seg.line, p));
    }
    return out;
  }

  static final _tokenSplit = RegExp(r'\s+');

  /// 토큰 종류: T 직책, D 부서, N 이름, C 회사 단서, '' 모름
  String _tokenClass(String tok) {
    if (_bigTitleRe.hasMatch(tok) || _enTitleRe.hasMatch(tok)) return 'T';
    if (_strongCompanyRe.hasMatch(tok) || (_weakCompanyRe.hasMatch(tok) && !_deptKoRe.hasMatch(tok))) return 'C';
    if (_deptKoRe.hasMatch(tok) || _deptEnRe.hasMatch(tok)) return 'D';
    if (nameScore(tok) >= 3.0 && !RegExp(r'^[A-Z]{2,}$').hasMatch(tok)) return 'N';
    return '';
  }

  List<_Seg> _classifyPart(int line, String p) {
    if (_isAddress(p)) return [_Seg(line, p, CardField.address)];
    final toks = p.split(_tokenSplit);
    if (toks.length >= 2) {
      final cls = toks.map(_tokenClass).toList();
      if (!cls.contains('') && (cls.contains('T') || cls.contains('D')) && cls.toSet().length >= 2) {
        final out = <_Seg>[];
        var i = 0;
        while (i < toks.length) {
          var j = i;
          while (j + 1 < toks.length && cls[j + 1] == cls[i]) {
            j++;
          }
          final text = toks.sublist(i, j + 1).join(' ');
          final f = switch (cls[i]) {
            'T' => CardField.title,
            'D' => CardField.dept,
            'C' => CardField.company,
            _ => CardField.name,
          };
          final s = _Seg(line, text, f);
          if (f == CardField.name) s.kind = 'nameInLine';
          out.add(s);
          i = j + 1;
        }
        for (final s in out) {
          s.sameLineTitle = true;
        }
        return out;
      }
      // 영문 직함 전체('Senior Manager', 'Head of Sales')
      if (cls.every((c) => c == 'T')) return [_Seg(line, p, CardField.title)];
    }
    if (toks.length == 1 && (_bigTitleRe.hasMatch(p) || _enTitleRe.hasMatch(p))) return [_Seg(line, p, CardField.title)];
    if (_strongCompanyRe.hasMatch(p)) return [_Seg(line, p, CardField.company, kind: 'strong')];
    if (toks.length <= 5 &&
        !RegExp(r'\d').hasMatch(p) &&
        toks.any((t) => _enTitleRe.hasMatch(t) && t.toLowerCase() != 'of')) {
      return [_Seg(line, p, CardField.title)];
    }
    if (toks.length <= 3 && (_deptKoRe.hasMatch(toks.last) || _deptEnRe.hasMatch(p)) && !_weakCompanyRe.hasMatch(p)) {
      return [_Seg(line, p, CardField.dept)];
    }
    if (_weakCompanyRe.hasMatch(p)) return [_Seg(line, p, CardField.other, kind: 'weakCompany')];
    return [_Seg(line, p, CardField.other, kind: 'unknown')];
  }

  List<CardItem> run() {
    if (_lines.isEmpty) return [];
    final prepared = prepareCardLines(_lines);

    var ord = 0;
    final all = <_Seg>[];
    for (final pl in prepared) {
      final base = _splitLine(pl.index, pl.line.text);
      for (final b in base) {
        final parts = b.kind == 'text' ? _classifyText(b) : [b];
        for (final p in parts) {
          p.order = ord++;
          p.size = pl.line.size;
          all.add(p);
        }
      }
    }

    // 주소 이어짐: 바로 앞 조각이 주소고 층·호·건물 단서만 있는 짧은 조각
    for (var i = 1; i < all.length; i++) {
      final s = all[i];
      if (s.field == CardField.other && all[i - 1].field == CardField.address && s.raw.length < 30 && _contRe.hasMatch(s.raw)) {
        s.field = CardField.address;
        s.kind = '';
      }
    }

    _resolve(all);
    _segs
      ..clear()
      ..addAll(all);
    return [for (final s in all) CardItem(s.line, s.raw, s.field, phone: s.phone)];
  }

  void _resolve(List<_Seg> all) {
    // 회사: 확실한 단서가 있는 첫 조각만 회사, 나머지 확실한 조각은 넣지 않음
    final strong = all.where((s) => s.kind == 'strong').toList();
    for (var i = 0; i < strong.length; i++) {
      if (i > 0) strong[i].field = CardField.other;
    }
    final hasCompany = all.any((s) => s.field == CardField.company);

    // 이름 후보: 모름 조각 + 이미 이름으로 갈린 조각
    final unknown = all.where((s) => s.field == CardField.other && (s.kind == 'unknown')).toList();
    final preName = all.where((s) => s.field == CardField.name).toList();
    final maxSize = all.fold<double>(0, (m, s) => math.max(m, s.size));
    final titleLines = <int>{
      for (final s in all)
        if (s.field == CardField.title) s.line,
    };
    final titleOrders = [for (final s in all) if (s.field == CardField.title) s.order];

    double total(_Seg s) {
      final base = nameScore(s.raw);
      if (base == 0) return 0;
      var t = base;
      if (titleOrders.any((o) => (o - s.order).abs() == 1)) t += 1.5;
      if (titleLines.contains(s.line)) t += 2.5;
      if (maxSize > 0 && s.size >= maxSize * .95) t += .5;
      return t;
    }

    _Seg? bestName;
    if (preName.isNotEmpty) {
      bestName = preName.first;
      for (final extra in preName.skip(1)) {
        extra.field = CardField.other;
      }
    } else {
      var best = 0.0;
      // 한글 이름 후보를 먼저, 없으면 영문
      final cands = unknown.where((s) => total(s) >= 2.5).toList();
      final ko = cands.where((s) => RegExp(r'[가-힣]').hasMatch(s.raw)).toList();
      final pool = ko.isNotEmpty ? ko : cands;
      for (final s in pool) {
        final t = total(s);
        if (t > best) {
          best = t;
          bestName = s;
        }
      }
    }
    if (bestName != null) {
      bestName.field = CardField.name;
      unknown.remove(bestName);
    }

    // 회사 단서가 약한 조각
    final weak = all.where((s) => s.kind == 'weakCompany').toList();
    for (final w in weak) {
      if (!hasCompany && !all.any((s) => s.field == CardField.company)) {
        w.field = CardField.company;
      } else if (_deptKoRe.hasMatch(w.raw.split(_tokenSplit).last) || _deptEnRe.hasMatch(w.raw)) {
        w.field = CardField.dept;
      }
    }
    // 그래도 회사가 없으면 남은 모름 조각 중 글자가 가장 큰 것 (같으면 위쪽)
    if (!all.any((s) => s.field == CardField.company)) {
      _Seg? pick;
      for (final s in unknown) {
        if (RegExp(r'\d').hasMatch(s.raw)) continue;
        final letters = RegExp(r'[가-힣A-Za-z]').allMatches(s.raw).length;
        if (letters < 2) continue;
        if (pick == null || s.size > pick.size * 1.05) pick = s;
      }
      if (pick != null) pick.field = CardField.company;
    }

    // 직책이 여럿이면 첫 줄만 (영문 중복 등은 넣지 않음). 줄이 다르고 뒤쪽이 영문이면 제외
    final titles = all.where((s) => s.field == CardField.title).toList();
    if (titles.length > 1) {
      final firstKo = titles.indexWhere((s) => RegExp(r'[가-힣]').hasMatch(s.raw));
      final keep = firstKo >= 0 ? titles[firstKo] : titles.first;
      for (final t in titles) {
        if (!identical(t, keep) && t.line != keep.line && !RegExp(r'[가-힣]').hasMatch(t.raw)) t.field = CardField.other;
      }
    }
    // 이름 옆 영문 이름은 이름 칸에 두지 않는다 (위에서 이미 하나만 이름)
  }
}

// ───────────────────────── vCard ─────────────────────────

String _vEsc(String s) => s
    .replaceAll(r'\', r'\\')
    .replaceAll(RegExp(r'\r?\n'), r'\n')
    .replaceAll(',', r'\,')
    .replaceAll(';', r'\;');

/// 연락처 한 건을 vCard 3.0 글자(UTF-8, 줄 끝 CRLF)로. 카톡·문자·메일로 보내 받는 쪽 연락처 앱이 읽는다.
/// 빈 칸은 넣지 않는다. 이름이 없으면 회사, 그것도 없으면 첫 번호를 표시 이름으로 쓴다.
String buildVCard({
  String name = '',
  String company = '',
  String dept = '',
  String title = '',
  List<String> mobiles = const [],
  List<String> phones = const [],
  List<String> faxes = const [],
  List<String> emails = const [],
  String address = '',
  List<String> webs = const [],
}) {
  List<String> clean(List<String> l) => [for (final e in l) if (e.trim().isNotEmpty) e.trim()];
  final n = name.trim().replaceAll(RegExp(r'\s+'), ' ');
  final fn = n.isNotEmpty
      ? n
      : company.trim().isNotEmpty
          ? company.trim()
          : [...clean(mobiles), ...clean(phones), ...clean(emails)].firstOrNull ?? '이름 없음';
  final b = <String>['BEGIN:VCARD', 'VERSION:3.0', 'FN:${_vEsc(fn)}'];
  // N: 성;이름;;; 한국 이름은 성(한 글자, 두 글자 성)과 이름으로, 그 밖은 마지막 단어를 성으로
  if (n.isNotEmpty) {
    String family = '', given = n;
    if (RegExp(r'^[가-힣]{2,5}$').hasMatch(n)) {
      final two = n.length >= 3 && _surname2.contains(n.substring(0, 2));
      family = n.substring(0, two ? 2 : 1);
      given = n.substring(two ? 2 : 1);
    } else if (n.contains(' ')) {
      final i = n.lastIndexOf(' ');
      family = n.substring(i + 1);
      given = n.substring(0, i);
    }
    b.add('N:${_vEsc(family)};${_vEsc(given)};;;');
  } else {
    b.add('N:;${_vEsc(fn)};;;');
  }
  if (company.trim().isNotEmpty || dept.trim().isNotEmpty) {
    b.add('ORG:${_vEsc(company.trim())}${dept.trim().isNotEmpty ? ';${_vEsc(dept.trim())}' : ''}');
  }
  if (title.trim().isNotEmpty) b.add('TITLE:${_vEsc(title.trim())}');
  for (final p in clean(mobiles)) {
    b.add('TEL;TYPE=CELL:${_vEsc(p)}');
  }
  for (final p in clean(phones)) {
    b.add('TEL;TYPE=WORK,VOICE:${_vEsc(p)}');
  }
  for (final p in clean(faxes)) {
    b.add('TEL;TYPE=WORK,FAX:${_vEsc(p)}');
  }
  for (final e in clean(emails)) {
    b.add('EMAIL;TYPE=INTERNET,WORK:${_vEsc(e)}');
  }
  if (address.trim().isNotEmpty) {
    b.add('ADR;TYPE=WORK:;;${_vEsc(address.trim().replaceAll(RegExp(r'\s*\n\s*'), ' '))};;;;');
  }
  for (final w in clean(webs)) {
    b.add('URL:${_vEsc(w)}');
  }
  b.add('END:VCARD');
  return '${b.join('\r\n')}\r\n';
}

/// 공유할 .vcf 파일 이름 (파일 이름에 못 쓰는 글자는 뺀다).
String vCardFileName(String name, String company) {
  var base = (name.trim().isNotEmpty ? name : company).trim().replaceAll(RegExp(r'[\\/:*?"<>|\r\n]'), '').replaceAll(RegExp(r'\s+'), ' ');
  if (base.isEmpty) base = '명함';
  if (base.length > 40) base = base.substring(0, 40);
  return '$base.vcf';
}
