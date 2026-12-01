import 'package:flutter/services.dart';
import 'package:local_auth/local_auth.dart';
import 'package:local_auth_android/local_auth_android.dart';

/// 비밀폴더 본인 확인과 화면 캡처 막기.
///
/// 잠금 방식은 폰이 가진 생체인증 또는 화면 잠금(local_auth). 앱 자체 PIN은 없다.
/// 오류 코드는 사람에게 보이지 않는다. 항상 한국어 안내문만 돌려준다.
class VaultAuth {
  static final _auth = LocalAuthentication();
  static const _secure = MethodChannel('bookscan/secure');

  /// 인증 창이 떠 있는 동안 true. 인증 창 때문에 앱이 잠시 배경으로 간 것을 '배경 갔다 옴'으로 세지 않기 위해 쓴다.
  static bool busy = false;

  static int _external = 0;

  /// 사진 고르기·저장 창·공유 창·인쇄처럼 일부러 앱 밖 화면을 띄우는 동안은 '배경으로 갔다'고 보지 않는다
  /// (그렇지 않으면 저장 창 하나 열 때마다 비밀폴더가 잠기고 열려 있던 문서 화면이 닫힌다).
  static bool get inExternal => _external > 0;

  static Future<T> external<T>(Future<T> Function() task) async {
    _external++;
    try {
      return await task();
    } finally {
      _external--;
    }
  }

  /// 본인 확인. 성공이면 (true, null), 아니면 (false, 사람에게 보여 줄 안내문).
  /// 사용자가 창을 닫은 경우는 안내문이 null 이라 조용히 넘어간다.
  static Future<(bool, String?)> authenticate({String reason = '비밀폴더를 열려면 본인 확인이 필요합니다'}) async {
    if (busy) return (false, null);
    busy = true;
    try {
      bool supported;
      try {
        supported = await _auth.isDeviceSupported();
      } catch (_) {
        supported = false;
      }
      if (!supported) return (false, kNoScreenLockMessage);
      final ok = await _auth.authenticate(
        localizedReason: reason,
        authMessages: const [
          AndroidAuthMessages(signInTitle: '비밀폴더', signInHint: '지문이나 화면 잠금으로 확인하세요', cancelButton: '취소'),
        ],
      );
      return ok ? (true, null) : (false, kAuthFailedMessage);
    } on LocalAuthException catch (e) {
      return (false, messageForCode(e.code));
    } catch (_) {
      return (false, kAuthFailedMessage);
    } finally {
      busy = false;
    }
  }

  static const String kNoScreenLockMessage = '폰에 화면 잠금을 먼저 설정해 주세요. 설정에서 PIN·패턴·비밀번호나 지문을 등록하면 비밀폴더를 쓸 수 있습니다.';
  static const String kAuthFailedMessage = '본인 확인에 실패했습니다. 다시 시도해 주세요.';

  /// 인증 오류 종류별 한국어 안내. 취소는 null(조용히 닫기).
  static String? messageForCode(LocalAuthExceptionCode code) => switch (code) {
        LocalAuthExceptionCode.userCanceled ||
        LocalAuthExceptionCode.systemCanceled ||
        LocalAuthExceptionCode.userRequestedFallback =>
          null,
        LocalAuthExceptionCode.noCredentialsSet ||
        LocalAuthExceptionCode.noBiometricsEnrolled ||
        LocalAuthExceptionCode.noBiometricHardware =>
          kNoScreenLockMessage,
        LocalAuthExceptionCode.temporaryLockout || LocalAuthExceptionCode.biometricLockout =>
          '인증 시도가 너무 많았습니다. 잠시 뒤에 다시 하거나 폰 화면 잠금으로 확인해 주세요.',
        LocalAuthExceptionCode.timeout => '시간이 지나 확인이 끝났습니다. 다시 시도해 주세요.',
        LocalAuthExceptionCode.authInProgress => null,
        _ => kAuthFailedMessage,
      };

  /// 스크린샷·최근 앱 미리보기 막기(FLAG_SECURE). 켜기에 실패하면 false (비밀폴더를 열지 않는다).
  static Future<bool> setSecure(bool on) async {
    try {
      return (await _secure.invokeMethod<bool>('setSecure', {'on': on})) == on;
    } catch (_) {
      return false;
    }
  }
}
