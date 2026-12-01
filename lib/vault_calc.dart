// 비밀폴더의 순수 계산. Flutter·파일·플랫폼에 기대지 않아서 PC에서 `dart test`로 시험한다.
//
// 화면은 문서 목록을 직접 걸러 쓰지 않고 여기 함수만 거친다. 그래서 "잠긴 문서가 어디에 새는가"를 PC에서 시험할 수 있다.

/// 지금 화면에 올릴 문서들. 보통 화면([vaultOpen] false)에서는 잠기지 않은 문서만,
/// 비밀폴더 화면([vaultOpen] true)에서는 잠긴 문서만 남긴다. 목록·폴더 칩·태그·문서 수·검색이 모두 이 결과에서 시작한다.
List<T> listedDocs<T>(Iterable<T> all, bool Function(T) isLocked, {required bool vaultOpen}) =>
    [for (final d in all) if (isLocked(d) == vaultOpen) d];

/// 폴더 칩에 보일 폴더 이름들 (가나다순, 중복 없음). 잠긴 문서의 폴더는 보통 화면에서 빠진다.
List<String> listedFolders<T>(Iterable<T> all, bool Function(T) isLocked, String? Function(T) folderOf,
    {required bool vaultOpen}) {
  final out = <String>{};
  for (final d in listedDocs(all, isLocked, vaultOpen: vaultOpen)) {
    final f = folderOf(d);
    if (f != null) out.add(f);
  }
  return out.toList()..sort();
}

/// 폴더별 문서 수 (키 null 은 폴더 없는 문서). 잠긴 문서는 보통 화면 개수에서 빠진다.
Map<String?, int> listedFolderCounts<T>(Iterable<T> all, bool Function(T) isLocked, String? Function(T) folderOf,
    {required bool vaultOpen}) {
  final out = <String?, int>{};
  for (final d in listedDocs(all, isLocked, vaultOpen: vaultOpen)) {
    out[folderOf(d)] = (out[folderOf(d)] ?? 0) + 1;
  }
  return out;
}

/// 백업 대상에 잠긴 문서가 하나라도 있으면 암호를 반드시 받는다.
bool backupNeedsPassword(Iterable<bool> lockedFlags) => lockedFlags.any((l) => l);

/// 백업 암호 입력 검사. 문제가 없으면 null, 있으면 사람에게 보여 줄 한국어 문장.
String? checkBackupPassword(String password, String confirm, {int minLength = 4}) {
  if (password.isEmpty) return '암호를 입력해 주세요.';
  if (password.runes.length < minLength) return '암호는 $minLength자 이상으로 해 주세요.';
  if (password != confirm) return '암호 두 칸이 서로 다릅니다.';
  return null;
}
