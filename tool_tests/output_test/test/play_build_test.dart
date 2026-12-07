import 'package:output_test/play_build.dart';
import 'package:test/test.dart';

void main() {
  test('GitHub 배포판(PLAY 없음)은 자체 업데이트와 앱 공유가 보인다', () {
    expect(selfUpdateEnabled(playBuild: false), isTrue);
    expect(githubShareEnabled(playBuild: false), isTrue);
  });

  test('플레이 배포판은 자체 업데이트와 앱 공유가 감춰진다', () {
    expect(selfUpdateEnabled(playBuild: true), isFalse);
    expect(githubShareEnabled(playBuild: true), isFalse);
  });

  test('--dart-define 없이 시험하면 kPlayBuild 는 false (기본 동작 유지)', () {
    expect(kPlayBuild, isFalse);
    expect(selfUpdateEnabled(), isTrue);
  });
}
