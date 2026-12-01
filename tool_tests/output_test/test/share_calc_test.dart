import 'package:output_test/share_calc.dart';
import 'package:test/test.dart';

void main() {
  test('null·리스트 아님은 빈 목록', () {
    expect(cleanSharedPaths(null), isEmpty);
    expect(cleanSharedPaths('a.jpg'), isEmpty);
    expect(cleanSharedPaths(42), isEmpty);
  });
  test('문자열 아닌 것·빈 줄·중복을 거른다, 순서 유지', () {
    expect(cleanSharedPaths(['/c/a.jpg', null, 3, '  ', '', '/c/b.PNG', '/c/a.jpg']), ['/c/a.jpg', '/c/b.PNG']);
  });
  test('이미지가 아닌 확장자는 거르고 확장자 없는 것은 통과', () {
    expect(cleanSharedPaths(['/c/x.pdf', '/c/y.heic', '/c/noext', r'C:\d.v1\z.txt', '/c/.hidden']),
        ['/c/y.heic', '/c/noext', '/c/.hidden']);
  });
}
