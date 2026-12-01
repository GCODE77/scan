/// 다른 앱의 공유하기로 받은 사진 경로 목록을 다듬는 순수 함수 (14단계, v0.42.0).
/// 네이티브가 보낸 값(null·문자열이 아닌 것·빈 줄·중복·이미지가 아닌 확장자)을 걸러 낸다.
library;

const _imageExt = {'jpg', 'jpeg', 'png', 'webp', 'heic', 'heif', 'bmp', 'gif', 'tif', 'tiff', 'dng'};

/// 확장자가 없는 경로는 통과(안드로이드가 content 이름 그대로 복사하므로 mime 은 네이티브가 이미 검사했다).
List<String> cleanSharedPaths(Object? raw) {
  if (raw is! List) return const [];
  final seen = <String>{};
  final out = <String>[];
  for (final v in raw) {
    if (v is! String) continue;
    final p = v.trim();
    if (p.isEmpty || !seen.add(p)) continue;
    final name = p.split(RegExp(r'[\/]')).last;
    final dot = name.lastIndexOf('.');
    if (dot > 0 && dot < name.length - 1 && !_imageExt.contains(name.substring(dot + 1).toLowerCase())) continue;
    out.add(p);
  }
  return out;
}
