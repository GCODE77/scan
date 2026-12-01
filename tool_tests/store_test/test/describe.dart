// DocData 의 모든 필드를 글자로 풀어 쓴다. 코덱의 JSON 변환을 쓰지 않으므로 직렬화 검사의 기준이 된다.
import 'package:store_test/store_codec.dart';

String descShape(ShapeData s) =>
    'top=${s.top} bottom=${s.bottom} spread=${s.spread} lb=${s.leftBow} rb=${s.rightBow}';

String descPage(PageData p) => [
      'id=${p.id}',
      'src=${p.src}',
      'w=${p.w}',
      'h=${p.h}',
      'det{${descShape(p.detShape)}}',
      'shape{${descShape(p.shape)}}',
      'part=${p.part}',
      'mode=${p.mode}',
      'turns=${p.turns}',
      'strength=${p.strength}',
      'cleaned=${p.cleaned}',
      'stamps=${[for (final s in p.stamps) '${s.rect}/${s.turns}']}',
      'ann=${[for (final a in p.annotations) '${a.kind}|${a.color}|${a.width}|${a.pts}|${a.rect}|${a.turns}']}',
      'ocr=${p.ocr == null ? 'null' : [for (final l in p.ocr!) '${l.text}|${l.box}']}',
      'mask=${p.hasMask}',
      'memo=${p.memo}',
    ].join(' ; ');

String descDoc(DocData d) => [
      'id=${d.id}',
      'name=${d.name}',
      'created=${d.created.toIso8601String()}',
      'updated=${d.updated.toIso8601String()}',
      'folder=${d.folder}',
      'tags=${d.tags}',
      'memo=${d.memo}',
      'ocrLang=${d.ocrLang}',
      'locked=${d.locked}',
      'pages=${[for (final p in d.pages) descPage(p)]}',
    ].join('\n');
