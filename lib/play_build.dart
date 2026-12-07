/// 구글 플레이 배포판 표시. `flutter build appbundle --dart-define=PLAY=true` 로 빌드하면 true.
/// GitHub 배포용 APK 는 이 값을 주지 않으므로 false(기존 동작 그대로).
const bool kPlayBuild = bool.fromEnvironment('PLAY');

/// 앱 안 자체 업데이트(GitHub 확인·APK 내려받기·설치)를 보여 줄지. 플레이 배포판에서는 감춘다
/// (플레이 정책상 앱이 스스로 APK 를 설치하는 기능과 REQUEST_INSTALL_PACKAGES 권한은 쓰지 않는다).
bool selfUpdateEnabled({bool playBuild = kPlayBuild}) => !playBuild;

/// "앱 공유하기"(GitHub APK 받는 곳을 보냄)를 보여 줄지. 플레이판에서는 외부 APK 배포를 안내하지 않으려고 감춘다.
bool githubShareEnabled({bool playBuild = kPlayBuild}) => !playBuild;
