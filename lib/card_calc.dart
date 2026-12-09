// 명함 촬영 판단 (순수 Dart, 시험은 tool_tests/output_test/test/card_calc_test.dart)

/// 명함 표준 비율 (긴 변 / 짧은 변). 국제 규격 85.6 x 54 mm, 국내 90 x 50 mm 는 1.8.
const double kCardRatio = 85.6 / 54.0;

/// 이 범위 안의 긴 변 / 짧은 변 비율이면 명함으로 본다.
const double kCardRatioMin = 1.45; // A4(1.414) 는 빼고, 국제 규격(1.585)보다 조금 느슨하게
const double kCardRatioMax = 2.0;

/// 긴 변 / 짧은 변 (0 이하 크기면 0).
double longShortRatio(double w, double h) {
  if (w <= 0 || h <= 0) return 0;
  return w >= h ? w / h : h / w;
}

/// 펴진 페이지 크기가 명함 모양인지.
bool looksLikeCard(double w, double h) {
  final r = longShortRatio(w, h);
  return r >= kCardRatioMin && r <= kCardRatioMax;
}

/// 한 사진에서 여러 장이 나왔을 때 명함으로 쓸 한 장의 번호.
/// 명함 모양인 것 중 넓이가 가장 큰 것, 없으면 그냥 가장 큰 것. 빈 목록이면 -1.
int pickCardIndex(List<(double, double)> sizes) {
  var best = -1;
  var bestCard = false;
  var bestArea = -1.0;
  for (var i = 0; i < sizes.length; i++) {
    final (w, h) = sizes[i];
    final card = looksLikeCard(w, h);
    final area = w * h;
    if (best < 0 || (card && !bestCard) || (card == bestCard && area > bestArea)) {
      best = i;
      bestCard = card;
      bestArea = area;
    }
  }
  return best;
}

/// 촬영 화면 위 명함 윤곽 안내 사각형. 화면(w x h) 가운데에 가로로 놓인 명함 비율로,
/// 가로 여백은 [margin](비율)만큼, 세로가 모자라면 세로에 맞춘다.
({double left, double top, double width, double height}) cardGuideRect(double w, double h,
    {double margin = 0.08}) {
  var gw = w * (1 - 2 * margin);
  var gh = gw / kCardRatio;
  final maxH = h * (1 - 2 * margin);
  if (gh > maxH) {
    gh = maxH;
    gw = gh * kCardRatio;
  }
  return (left: (w - gw) / 2, top: (h - gh) / 2, width: gw, height: gh);
}
