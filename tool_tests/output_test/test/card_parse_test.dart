import 'package:output_test/card_parse.dart';
import 'package:test/test.dart';

/// 합성 명함: (글자, 글자 높이) 목록을 위에서 아래로 쌓아 OCR 줄 상자로 만든다.
List<CardLine> layout(List<(String, double)> rows) {
  final out = <CardLine>[];
  var y = 40.0;
  for (final (t, h) in rows) {
    out.add(CardLine(t, 40, y, 40 + t.runes.length * h * .6, y + h));
    y += h + 14;
  }
  return out;
}

class Card {
  Card(this.id, this.rows, this.exp);
  final String id;
  final List<(String, double)> rows;
  // 기대값: 칸 이름 -> 값(전화·메일·웹은 '|'로 여러 개)
  final Map<String, String> exp;
}

final cards = <Card>[
  Card('01 표준 한국어', [
    ('(주)한빛테크', 34),
    ('홍길동 부장', 30),
    ('영업1팀', 20),
    ('서울특별시 강남구 테헤란로 123 한빛빌딩 5층', 18),
    ('Tel. 02-1234-5678', 18),
    ('Fax. 02-1234-5679', 18),
    ('Mobile 010-1234-5678', 18),
    ('hong@hanbit.co.kr', 18),
    ('www.hanbit.co.kr', 18),
  ], {
    'name': '홍길동', 'company': '(주)한빛테크', 'dept': '영업1팀', 'title': '부장',
    'mobile': '010-1234-5678', 'phone': '02-1234-5678', 'fax': '02-1234-5679',
    'email': 'hong@hanbit.co.kr', 'web': 'www.hanbit.co.kr',
  }),
  Card('02 한 줄에 T와 F', [
    ('새봄산업㈜', 36),
    ('김민준', 32),
    ('대표이사', 20),
    ('T 02-555-1234 F 02-555-1235', 18),
    ('M 010-9876-5432', 18),
    ('mjkim@saebom.com', 18),
  ], {
    'name': '김민준', 'company': '새봄산업㈜', 'title': '대표이사',
    'mobile': '010-9876-5432', 'phone': '02-555-1234', 'fax': '02-555-1235', 'email': 'mjkim@saebom.com',
  }),
  Card('03 +82 표기, 영문 혼합', [
    ('이지수', 32),
    ('Lee Jisoo', 20),
    ('Manager', 20),
    ('Global Sales Team', 20),
    ('(주)글로벌웍스', 30),
    ('T +82 2 3456 7890', 18),
    ('M +82 10 2345 6789', 18),
    ('jisoo.lee@globalworks.kr', 18),
  ], {
    'name': '이지수', 'company': '(주)글로벌웍스', 'title': 'Manager',
    'mobile': '010-2345-6789', 'phone': '02-3456-7890', 'email': 'jisoo.lee@globalworks.kr',
  }),
  Card('04 영문 전용', [
    ('Acme Technologies Inc.', 34),
    ('John Smith', 30),
    ('Senior Software Engineer', 20),
    ('Tel: +82-31-123-4567', 18),
    ('Fax: +82-31-123-4568', 18),
    ('Mobile: +82-10-9999-8888', 18),
    ('john.smith@acme.com', 18),
    ('123 Pangyo-ro, Bundang-gu, Seongnam-si, Gyeonggi-do, Korea', 16),
    ('www.acme.com', 18),
  ], {
    'name': 'John Smith', 'company': 'Acme Technologies Inc.', 'title': 'Senior Software Engineer',
    'mobile': '010-9999-8888', 'phone': '031-123-4567', 'fax': '031-123-4568',
    'email': 'john.smith@acme.com', 'web': 'www.acme.com',
    'address': '123 Pangyo-ro, Bundang-gu, Seongnam-si, Gyeonggi-do, Korea',
  }),
  Card('05 회사명이 이름처럼 (이마트풍)', [
    ('이마트', 40),
    ('박서준 과장', 26),
    ('구매팀', 18),
    ('02-3939-4040', 18),
    ('010-4040-5050', 18),
    ('sjpark@emart.example.com', 18),
  ], {
    'name': '박서준', 'company': '이마트', 'title': '과장', 'dept': '구매팀',
    'mobile': '010-4040-5050', 'phone': '02-3939-4040', 'email': 'sjpark@emart.example.com',
  }),
  Card('06 회사명 2글자가 이름처럼 (한솔)', [
    ('한솔', 44),
    ('정우성', 24),
    ('대리', 18),
    ('Tel 031-777-1111', 18),
    ('H.P 010-7777-2222', 18),
  ], {
    'name': '정우성', 'company': '한솔', 'title': '대리',
    'mobile': '010-7777-2222', 'phone': '031-777-1111',
  }),
  Card('07 법률사무소', [
    ('김앤장 법률사무소', 34),
    ('최유진 변호사', 26),
    ('서울특별시 종로구 사직로 8길 39 세양빌딩', 16),
    ('T 02-3703-1114', 18),
    ('F 02-737-9091', 18),
    ('yjchoi@kimlaw.example.com', 18),
  ], {
    'name': '최유진', 'company': '김앤장 법률사무소', 'title': '변호사',
    'phone': '02-3703-1114', 'fax': '02-737-9091', 'email': 'yjchoi@kimlaw.example.com',
  }),
  Card('08 이름 옆 영문 이름', [
    ('(주)미래소프트', 32),
    ('박지훈 | Jihoon Park', 28),
    ('책임연구원', 18),
    ('R&D센터', 18),
    ('010-2222-3333', 18),
    ('jhpark@mirae-soft.com', 18),
  ], {
    'name': '박지훈', 'company': '(주)미래소프트', 'title': '책임연구원',
    'mobile': '010-2222-3333', 'email': 'jhpark@mirae-soft.com',
  }),
  Card('09 직통·대표·H.P', [
    ('대한전기 주식회사', 32),
    ('강태현', 30),
    ('차장', 18),
    ('대표전화 02-3333-4444', 18),
    ('직통 02-3333-4455', 18),
    ('팩스 02-3333-4466', 18),
    ('H.P 010-3333-4477', 18),
    ('e-mail : kim3333@daehan.co.kr', 18),
  ], {
    'name': '강태현', 'company': '대한전기 주식회사', 'title': '차장',
    'mobile': '010-3333-4477', 'phone': '02-3333-4444|02-3333-4455', 'fax': '02-3333-4466',
    'email': 'kim3333@daehan.co.kr',
  }),
  Card('10 메일에 공백(OCR)', [
    ('윤서진', 30),
    ('주무관', 18),
    ('행정안전과', 18),
    ('E-mail : sjyoon @ nara.go.kr', 18),
    ('Tel 044-200-1234', 18),
  ], {
    'name': '윤서진', 'title': '주무관', 'dept': '행정안전과',
    'phone': '044-200-1234', 'email': 'sjyoon@nara.go.kr',
  }),
  Card('11 번호 뒤 (T) (F) 표기', [
    ('(주)다온', 34),
    ('황보민석', 30),
    ('이사', 18),
    ('02-777-8888 (T)', 18),
    ('02-777-8889 (F)', 18),
    ('010-1212-3434', 18),
  ], {
    'name': '황보민석', 'company': '(주)다온', 'title': '이사',
    'mobile': '010-1212-3434', 'phone': '02-777-8888', 'fax': '02-777-8889',
  }),
  Card('12 이름과 직책 한 줄, 부서 별도', [
    ('(주)다온', 34),
    ('김영희 팀장', 30),
    ('경영지원팀', 18),
    ('Tel 02-6000-7000', 18),
    ('Mobile 010-6000-7001', 18),
    ('yhkim@daon.example.com', 18),
  ], {
    'name': '김영희', 'company': '(주)다온', 'title': '팀장', 'dept': '경영지원팀',
    'mobile': '010-6000-7001', 'phone': '02-6000-7000', 'email': 'yhkim@daon.example.com',
  }),
  Card('13 직책이 이름 앞', [
    ('청운건설(주)', 34),
    ('대표이사 최민수', 28),
    ('경기도 수원시 영통구 광교로 107', 16),
    ('Tel 031-888-0001', 18),
    ('Fax 031-888-0002', 18),
  ], {
    'name': '최민수', 'company': '청운건설(주)', 'title': '대표이사',
    'phone': '031-888-0001', 'fax': '031-888-0002',
    'address': '경기도 수원시 영통구 광교로 107',
  }),
  Card('14 꼬리표 없는 번호', [
    ('(주)나눔유통', 32),
    ('오세훈', 28),
    ('부장', 18),
    ('02-6666-7777', 18),
    ('010-5555-6666', 18),
    ('shoh@nanum.example.com', 18),
  ], {
    'name': '오세훈', 'company': '(주)나눔유통', 'title': '부장',
    'mobile': '010-5555-6666', 'phone': '02-6666-7777', 'email': 'shoh@nanum.example.com',
  }),
  Card('15 붙여 쓴 번호', [
    ('(주)빛나', 32),
    ('류하윤', 28),
    ('사원', 18),
    ('Tel 0212345678', 18),
    ('Mobile 01077778888', 18),
  ], {
    'name': '류하윤', 'company': '(주)빛나', 'title': '사원',
    'mobile': '010-7777-8888', 'phone': '02-1234-5678',
  }),
  Card('16 네 글자 이름', [
    ('대한상사 주식회사', 34),
    ('남궁민수 이사', 28),
    ('T 02-9000-1000', 18),
    ('M 010-9000-1001', 18),
    ('ms.namgung@daehan-trade.example.com', 18),
  ], {
    'name': '남궁민수', 'company': '대한상사 주식회사', 'title': '이사',
    'mobile': '010-9000-1001', 'phone': '02-9000-1000', 'email': 'ms.namgung@daehan-trade.example.com',
  }),
  Card('17 주소 두 줄', [
    ('(주)판교랩', 32),
    ('서하준 선임', 26),
    ('경기도 성남시 분당구 판교로 256번길 25', 16),
    ('(삼평동) 테크노빌딩 B동 305호', 16),
    ('T 031-700-1000', 18),
    ('F 031-700-1001', 18),
    ('M 010-7000-1002', 18),
    ('hjseo@pangyolab.example.com', 18),
  ], {
    'name': '서하준', 'company': '(주)판교랩', 'title': '선임',
    'mobile': '010-7000-1002', 'phone': '031-700-1000', 'fax': '031-700-1001',
    'email': 'hjseo@pangyolab.example.com',
    'address': '경기도 성남시 분당구 판교로 256번길 25 (삼평동) 테크노빌딩 B동 305호',
  }),
  Card('18 영문 전용 2', [
    ('Hanbit Co., Ltd.', 34),
    ('Gildong Hong', 30),
    ('Director', 20),
    ('T. 02-1234-5678 / F. 02-1234-5679', 18),
    ('gdhong@hanbit.example.com', 18),
  ], {
    'name': 'Gildong Hong', 'company': 'Hanbit Co., Ltd.', 'title': 'Director',
    'phone': '02-1234-5678', 'fax': '02-1234-5679', 'email': 'gdhong@hanbit.example.com',
  }),
  Card('19 대표번호 1588', [
    ('(주)행복나래', 34),
    ('임수정', 28),
    ('과장', 18),
    ('대표번호 1588-1234', 18),
    ('010-8888-9999', 18),
    ('sjim@happy.example.com', 18),
  ], {
    'name': '임수정', 'company': '(주)행복나래', 'title': '과장',
    'mobile': '010-8888-9999', 'phone': '1588-1234', 'email': 'sjim@happy.example.com',
  }),
  Card('20 부서·직책·이름 한 줄', [
    ('(주)누리미디어', 34),
    ('마케팅팀 과장 이수진', 26),
    ('Tel 02-5000-6000 Fax 02-5000-6001', 18),
    ('010-5000-6002', 18),
    ('sjlee@nuri.example.com', 18),
  ], {
    'name': '이수진', 'company': '(주)누리미디어', 'title': '과장', 'dept': '마케팅팀',
    'mobile': '010-5000-6002', 'phone': '02-5000-6000', 'fax': '02-5000-6001', 'email': 'sjlee@nuri.example.com',
  }),
];

/// 같은 높이의 한 행에 여러 상자를 왼쪽부터 놓는다 (ML Kit 이 꼬리표와 번호를 다른 줄로 줄 때).
/// 글자에 '\n' 이 있으면 블록 하나(여러 줄을 합친 상자)로 본다.
List<CardLine> layoutRows(List<List<(String, double)>> rows) {
  final out = <CardLine>[];
  var y = 40.0;
  for (final row in rows) {
    var x = 40.0;
    var rowH = 0.0;
    for (final (t, h) in row) {
      final ls = t.split('\n');
      final w = ls.map((e) => e.runes.length).reduce((a, b) => a > b ? a : b) * h * .6;
      final bh = h * ls.length + 6.0 * (ls.length - 1);
      out.add(CardLine(t, x, y, x + w, y + bh));
      x += w + 30;
      if (bh > rowH) rowH = bh;
    }
    y += rowH + 14;
  }
  return out;
}

class OcrCard {
  OcrCard(this.id, this.rows, this.exp);
  final String id;
  final List<List<(String, double)>> rows;
  final Map<String, String> exp;
}

/// 실제 ML Kit 출력에서 흔한 모양 (15단계 추가 견본)
final ocrCards = <OcrCard>[
  OcrCard('21 꼬리표가 다른 줄', [
    [('(주)다온', 34)],
    [('박서준 과장', 28)],
    [('Tel', 18)],
    [('02-777-8888', 18)],
    [('Mobile', 18)],
    [('010-3333-4444', 18)],
    [('Fax', 18)],
    [('02-777-8889', 18)],
    [('E-mail', 18)],
    [('sj.park@daon.kr', 18)],
  ], {
    'name': '박서준', 'company': '(주)다온', 'title': '과장',
    'mobile': '010-3333-4444', 'phone': '02-777-8888', 'fax': '02-777-8889', 'email': 'sj.park@daon.kr',
  }),
  OcrCard('22 꼬리표와 번호가 같은 행 다른 상자', [
    [('주식회사 누리소프트', 30)],
    [('최유리', 30), ('선임연구원', 18)],
    [('T', 18), ('031-456-7890', 18)],
    [('F', 18), ('031-456-7891', 18)],
    [('M', 18), ('010-5555-6666', 18)],
    [('E', 18), ('yuri@nurisoft.com', 18)],
  ], {
    'name': '최유리', 'company': '주식회사 누리소프트', 'title': '선임연구원',
    'mobile': '010-5555-6666', 'phone': '031-456-7890', 'fax': '031-456-7891', 'email': 'yuri@nurisoft.com',
  }),
  OcrCard('23 번호가 두 줄로 쪼개짐', [
    [('㈜한결물산', 32)],
    [('정하늘 차장', 28)],
    [('Mobile 010-2222-', 18)],
    [('3333', 18)],
    [('Tel 02-345-', 18)],
    [('6789', 18)],
    [('hn.jung@hangyeol.co.kr', 18)],
  ], {
    'name': '정하늘', 'company': '㈜한결물산', 'title': '차장',
    'mobile': '010-2222-3333', 'phone': '02-345-6789', 'email': 'hn.jung@hangyeol.co.kr',
  }),
  OcrCard('24 O와 0, l과 1 혼동', [
    [('(주)빛나래', 32)],
    [('윤서연 대리', 28)],
    [('M. O1O-5678-l234', 18)],
    [('T. 02-55O-1234', 18)],
    [('F. O2-55O-1235', 18)],
    [('sy.yoon@bitnarae.com', 18)],
  ], {
    'name': '윤서연', 'company': '(주)빛나래', 'title': '대리',
    'mobile': '010-5678-1234', 'phone': '02-550-1234', 'fax': '02-550-1235', 'email': 'sy.yoon@bitnarae.com',
  }),
  OcrCard('25 번호 사이 공백·점·괄호', [
    [('미래건설(주)', 32)],
    [('한지민 부장', 28)],
    [('H.P (010) 7777 8888', 18)],
    [('Tel. (02) 555 . 1234', 18)],
    [('Fax 02 . 555 . 1235', 18)],
    [('jm.han@miraeenc.co.kr', 18)],
  ], {
    'name': '한지민', 'company': '미래건설(주)', 'title': '부장',
    'mobile': '010-7777-8888', 'phone': '02-555-1234', 'fax': '02-555-1235', 'email': 'jm.han@miraeenc.co.kr',
  }),
  OcrCard('26 메일 @ 앞뒤와 점 뒤 공백', [
    [('(주)미래로', 32)],
    [('최정훈 팀장', 28)],
    [('E-mail : jh.choi @ mirae . co . kr', 18)],
    [('M 010-1212-3434', 18)],
  ], {
    'name': '최정훈', 'company': '(주)미래로', 'title': '팀장',
    'mobile': '010-1212-3434', 'email': 'jh.choi@mirae.co.kr',
  }),
  OcrCard('27 E-mail: 접두가 붙음', [
    [('별빛상사', 32)],
    [('강다은', 30)],
    [('과장', 18)],
    [('E-mail:daeun@byeolbit.com', 18)],
    [('Email.kang@byeolbit.com', 18)],
    [('Mobile.010-4545-6767', 18)],
  ], {
    'name': '강다은', 'title': '과장',
    'mobile': '010-4545-6767', 'email': 'daeun@byeolbit.com|kang@byeolbit.com',
  }),
  OcrCard('28 영문 이름 대문자', [
    [('BRIGHT SOLUTIONS CO., LTD.', 26)],
    [('DAVID KIM', 30)],
    [('Sales Director', 18)],
    [('T. +82-2-123-4567', 18)],
    [('M. +82-10-1111-2222', 18)],
    [('david.kim@bright.com', 18)],
  ], {
    'name': 'DAVID KIM', 'company': 'BRIGHT SOLUTIONS CO., LTD.',
    'mobile': '010-1111-2222', 'phone': '02-123-4567', 'email': 'david.kim@bright.com',
  }),
  OcrCard('29 로고 글자가 가장 큼', [
    [('한빛', 64)],
    [('(주)한빛정보통신', 20)],
    [('정우성', 26)],
    [('대리', 16)],
    [('M 010-8080-9090', 16)],
    [('T 02-808-9090', 16)],
    [('ws.jung@hanbitict.com', 16)],
  ], {
    'name': '정우성', 'company': '(주)한빛정보통신', 'title': '대리',
    'mobile': '010-8080-9090', 'phone': '02-808-9090', 'email': 'ws.jung@hanbitict.com',
  }),
  OcrCard('30 로고 영문이 가장 큼, 회사명 약한 단서', [
    [('SAMHWA', 60)],
    [('삼화페인트공업', 20)],
    [('오민석 과장', 24)],
    [('휴대폰 010-6060-7070', 16)],
    [('ms.oh@samhwa.com', 16)],
  ], {
    'name': '오민석', 'title': '과장',
    'mobile': '010-6060-7070', 'email': 'ms.oh@samhwa.com',
  }),
  OcrCard('31 블록 단위(여러 줄이 한 상자)', [
    [('(주)청솔기획', 30)],
    [('김철수\n대리', 26)],
    [('Tel 02-123-4567\nFax 02-123-4568\nMobile 010-2323-4545', 16)],
    [('cs.kim@cheongsol.kr\nwww.cheongsol.kr', 16)],
  ], {
    'name': '김철수', 'company': '(주)청솔기획', 'title': '대리',
    'mobile': '010-2323-4545', 'phone': '02-123-4567', 'fax': '02-123-4568',
    'email': 'cs.kim@cheongsol.kr', 'web': 'www.cheongsol.kr',
  }),
  OcrCard('32 블록: 꼬리표 열과 번호 열이 따로', [
    [('(주)두리반', 30)],
    [('문가영 실장', 26)],
    [('Tel\nFax\nMobile', 16), ('02-919-2020\n02-919-2021\n010-9191-2020', 16)],
    [('gy.moon@duriban.com', 16)],
  ], {
    'name': '문가영', 'company': '(주)두리반', 'title': '실장',
    'mobile': '010-9191-2020', 'phone': '02-919-2020', 'fax': '02-919-2021', 'email': 'gy.moon@duriban.com',
  }),
  OcrCard('33 글자 사이 띄운 이름, 공백 번호', [
    [('(주)바른손', 30)],
    [('이 순 신', 30)],
    [('영업부장', 18)],
    [('010 9876 5432', 18)],
    [('02 3210 7654', 18)],
    [('soonshin@bareunson.co.kr', 18)],
  ], {
    'name': '이순신', 'company': '(주)바른손', 'title': '영업부장',
    'mobile': '010-9876-5432', 'phone': '02-3210-7654', 'email': 'soonshin@bareunson.co.kr',
  }),
  OcrCard('34 한국어 꼬리표가 다른 줄', [
    [('푸른숲협회', 30)],
    [('신동엽 사무국장', 26)],
    [('휴대폰', 16), ('010-1004-2004', 16)],
    [('전화', 16), ('042-123-4567', 16)],
    [('팩스', 16), ('042-123-4568', 16)],
    [('이메일', 16), ('dy.shin@forest.or.kr', 16)],
  ], {
    'name': '신동엽', 'company': '푸른숲협회',
    'mobile': '010-1004-2004', 'phone': '042-123-4567', 'fax': '042-123-4568', 'email': 'dy.shin@forest.or.kr',
  }),
  OcrCard('35 메일이 두 줄로 쪼개짐', [
    [('(주)가온누리', 30)],
    [('배수지 매니저', 26)],
    [('M 010-3030-4040', 16)],
    [('E suji.bae.manager@', 16)],
    [('gaonnuri-global.co.kr', 16)],
  ], {
    'name': '배수지', 'company': '(주)가온누리', 'title': '매니저',
    'mobile': '010-3030-4040', 'email': 'suji.bae.manager@gaonnuri-global.co.kr',
  }),
  OcrCard('36 영문 꼬리표 뒤 I과 1 혼동, 콜론 붙음', [
    [('다솜전자(주)', 30)],
    [('류준열', 28), ('책임', 16)],
    [('Mobile:010-I234-5678', 16)],
    [('Tel:031-7O7-1234', 16)],
    [('Fax:031-7O7-1235', 16)],
    [('jy.ryu@dasom.co.kr', 16)],
  ], {
    'name': '류준열', 'company': '다솜전자(주)', 'title': '책임',
    'mobile': '010-1234-5678', 'phone': '031-707-1234', 'fax': '031-707-1235', 'email': 'jy.ryu@dasom.co.kr',
  }),
];

String _norm(String f, String v) {
  if (f == 'email' || f == 'web') return v.toLowerCase().trim();
  return v.replaceAll(RegExp(r'\s+'), '').toLowerCase();
}

Set<String> _set(String f, String v) => v.isEmpty ? {} : v.split(RegExp(r'[|\n]')).map((e) => _norm(f, e)).toSet();

const _fields = {
  'name': CardField.name,
  'company': CardField.company,
  'dept': CardField.dept,
  'title': CardField.title,
  'mobile': CardField.mobile,
  'phone': CardField.phone,
  'fax': CardField.fax,
  'email': CardField.email,
  'address': CardField.address,
  'web': CardField.web,
};

void main() {
  _vcardMain();
  group('전화번호 정규화', () {
    test('모양별', () {
      expect(normalizeKrPhone('+82 10 1234 5678'), '010-1234-5678');
      expect(normalizeKrPhone('+82-10-1234-5678'), '010-1234-5678');
      expect(normalizeKrPhone('+82 (0)10-1234-5678'), '010-1234-5678');
      expect(normalizeKrPhone('+82-2-123-4567'), '02-123-4567');
      expect(normalizeKrPhone('(02) 123-4567'), '02-123-4567');
      expect(normalizeKrPhone('02.1234.5678'), '02-1234-5678');
      expect(normalizeKrPhone('０１０－１２３４－５６７８'), '010-1234-5678');
      expect(normalizeKrPhone('0212345678'), '02-1234-5678');
      expect(normalizeKrPhone('0311234567'), '031-123-4567');
      expect(normalizeKrPhone('01012345678'), '010-1234-5678');
      expect(normalizeKrPhone('070-1234-5678'), '070-1234-5678');
      expect(normalizeKrPhone('1588-1234'), '1588-1234');
    });
    test('번호가 아닌 것', () {
      expect(normalizeKrPhone('서울 강남구 123-45'), isNull);
      expect(normalizeKrPhone('사업자 123-45-67890'), isNull);
      expect(normalizeKrPhone('06234'), isNull);
    });
    test('휴대폰 판별', () {
      expect(isMobileNumber('010-1234-5678'), isTrue);
      expect(isMobileNumber('02-1234-5678'), isFalse);
    });
  });

  test('빈 입력', () => expect(parseCard([]), isEmpty));

  test('한 줄 다중 번호는 조각으로 갈라진다', () {
    final items = parseCard(layout([('T 02-555-1234 F 02-555-1235', 18)]));
    final f = {for (final i in items) i.field: i.value};
    expect(f[CardField.phone], '02-555-1234');
    expect(f[CardField.fax], '02-555-1235');
  });

  test('칸 옮기기: 전화를 팩스로 바꿔도 번호 모양 유지', () {
    final items = parseCard(layout([('Tel 02-1234-5678', 18)]));
    items.first.field = CardField.fax;
    expect(cardFieldText(CardField.fax, items), '02-1234-5678');
    expect(cardFieldText(CardField.phone, items), '');
  });

  test('입력 줄 순서를 뒤집어도 같은 결과 (위치로 읽는 순서를 정한다)', () {
    for (final c in cards) {
      final lines = layout(c.rows);
      final a = buildCardData(parseCard(lines));
      final b = buildCardData(parseCard(lines.reversed.toList()));
      for (final f in CardField.values) {
        if (f == CardField.other) continue;
        expect(b[f], a[f], reason: '${c.id} $f');
      }
    }
  });

  test('틀린 입력: 글자 없는 줄, 기호만 있는 줄은 조각을 만들지 않는다', () {
    final items = parseCard(layout([('', 18), ('---', 18), ('  ', 18)]));
    expect(items, isEmpty);
  });

  void scoreGroup(String name, List<(String, List<CardLine>, Map<String, String>)> set) {
    group(name, () {
      // 칸별 (맞은 장 수, 대상 장 수)
      final hit = {for (final k in _fields.keys) k: 0};
      final tot = {for (final k in _fields.keys) k: 0};
      final misses = <String>[];

      for (final (id, lines, exp) in set) {
        test(id, () {
          final data = buildCardData(parseCard(lines));
          for (final k in _fields.keys) {
            final want = exp[k] ?? '';
            final got = data[_fields[k]!];
            if (want.isNotEmpty) {
              tot[k] = tot[k]! + 1;
              final ok = k == 'address' || k == 'company' || k == 'name' || k == 'title' || k == 'dept'
                  ? _norm(k, want) == _norm(k, got)
                  : _set(k, want).difference(_set(k, got)).isEmpty && _set(k, got).difference(_set(k, want)).isEmpty;
              if (ok) {
                hit[k] = hit[k]! + 1;
              } else {
                misses.add('$id [$k] 기대 "$want" / 결과 "$got"');
              }
            } else if (got.isNotEmpty && ['mobile', 'phone', 'fax', 'email'].contains(k)) {
              misses.add('$id [$k] 없어야 하는데 "$got"');
            }
          }
        });
      }

      test('항목별 정답률 (기준: 휴대폰·메일 95%, 전화·팩스 90%, 이름 80%)', () {
        for (final k in _fields.keys) {
          if (tot[k] == 0) continue;
          // ignore: avoid_print
          print('$name $k: ${hit[k]}/${tot[k]} = ${(100 * hit[k]! / tot[k]!).toStringAsFixed(0)}%');
        }
        // ignore: avoid_print
        misses.forEach(print);
        double r(String k) => hit[k]! / tot[k]!;
        expect(r('mobile'), greaterThanOrEqualTo(.95));
        expect(r('email'), greaterThanOrEqualTo(.95));
        expect(r('phone'), greaterThanOrEqualTo(.90));
        expect(r('fax'), greaterThanOrEqualTo(.90));
        expect(r('name'), greaterThanOrEqualTo(.80));
        expect(misses.where((m) => m.contains('없어야')), isEmpty);
      });
    });
  }

  scoreGroup('합성 명함 20장', [for (final c in cards) (c.id, layout(c.rows), c.exp)]);
  scoreGroup('실제 OCR 모양 ${ocrCards.length}장', [for (final c in ocrCards) (c.id, layoutRows(c.rows), c.exp)]);
  scoreGroup('합계 ${cards.length + ocrCards.length}장', [
    for (final c in cards) (c.id, layout(c.rows), c.exp),
    for (final c in ocrCards) (c.id, layoutRows(c.rows), c.exp),
  ]);
}

final _vcardMain = () {
  group('vCard', () {
    test('칸이 모두 있는 명함', () {
      final v = buildVCard(
        name: '홍길동', company: '(주)한빛, 테크', dept: '영업1팀', title: '부장',
        mobiles: ['010-1234-5678'], phones: ['02-1234-5678'], faxes: ['02-1234-5679'],
        emails: ['hong@hanbit.co.kr'], address: '서울특별시 강남구 테헤란로 123\n5층', webs: ['www.hanbit.co.kr'],
      );
      expect(v.startsWith('BEGIN:VCARD\r\nVERSION:3.0\r\n'), isTrue);
      expect(v.endsWith('END:VCARD\r\n'), isTrue);
      expect(v, contains('FN:홍길동\r\n'));
      expect(v, contains('N:홍;길동;;;\r\n'));
      expect(v, contains('ORG:(주)한빛\\, 테크;영업1팀\r\n'));
      expect(v, contains('TITLE:부장\r\n'));
      expect(v, contains('TEL;TYPE=CELL:010-1234-5678\r\n'));
      expect(v, contains('TEL;TYPE=WORK,VOICE:02-1234-5678\r\n'));
      expect(v, contains('TEL;TYPE=WORK,FAX:02-1234-5679\r\n'));
      expect(v, contains('EMAIL;TYPE=INTERNET,WORK:hong@hanbit.co.kr\r\n'));
      expect(v, contains('ADR;TYPE=WORK:;;서울특별시 강남구 테헤란로 123 5층;;;;\r\n'));
      expect(v, contains('URL:www.hanbit.co.kr\r\n'));
      // 줄은 모두 CRLF 로 끝나고 빈 줄이 없다
      expect(v.split('\r\n').where((l) => l.isEmpty).length, 1);
      expect(v.replaceAll('\r\n', '').contains('\n'), isFalse);
    });
    test('두 글자 성, 영문 이름', () {
      expect(buildVCard(name: '남궁민수'), contains('N:남궁;민수;;;'));
      expect(buildVCard(name: 'John Smith'), contains('N:Smith;John;;;'));
    });
    test('빈 칸은 넣지 않고, 이름이 없으면 회사를 표시 이름으로', () {
      final v = buildVCard(company: '새봄산업', mobiles: ['', ' ']);
      expect(v, contains('FN:새봄산업'));
      expect(v.contains('TEL'), isFalse);
      expect(v.contains('TITLE'), isFalse);
      expect(buildVCard(mobiles: ['010-1-2']), contains('FN:010-1-2'));
    });
    test('특수 글자 이스케이프', () => expect(buildVCard(name: r'a;b\c'), contains(r'FN:a\;b\\c')));
    test('파일 이름', () {
      expect(vCardFileName('홍길동', ''), '홍길동.vcf');
      expect(vCardFileName('', 'A/B:C'), 'ABC.vcf');
      expect(vCardFileName(' ', ''), '명함.vcf');
    });
  });
};
