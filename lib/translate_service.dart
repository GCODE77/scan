import 'dart:convert';
import 'dart:io';

import 'package:google_mlkit_translation/google_mlkit_translation.dart';
import 'package:path_provider/path_provider.dart';

import 'ocr.dart';
import 'translate_text.dart';

/// 번역에 쓰는 언어 한 가지. [code]는 번역 모델 이름(BCP-47)이기도 하다.
class TLang {
  const TLang(this.lang, this.label);

  final TranslateLanguage lang;
  final String label;

  String get code => lang.bcpCode;

  /// 일본어·중국어는 조각을 이을 때 띄우지 않는다
  bool get noSpace => lang == TranslateLanguage.japanese || lang == TranslateLanguage.chinese;
}

const kTranslateLangs = [
  TLang(TranslateLanguage.korean, '한국어'),
  TLang(TranslateLanguage.english, '영어'),
  TLang(TranslateLanguage.japanese, '일본어'),
  TLang(TranslateLanguage.chinese, '중국어'),
  TLang(TranslateLanguage.spanish, '스페인어'),
  TLang(TranslateLanguage.french, '프랑스어'),
  TLang(TranslateLanguage.german, '독일어'),
  TLang(TranslateLanguage.italian, '이탈리아어'),
  TLang(TranslateLanguage.portuguese, '포르투갈어'),
  TLang(TranslateLanguage.russian, '러시아어'),
  TLang(TranslateLanguage.vietnamese, '베트남어'),
  TLang(TranslateLanguage.thai, '태국어'),
  TLang(TranslateLanguage.indonesian, '인도네시아어'),
  TLang(TranslateLanguage.hindi, '힌디어'),
  TLang(TranslateLanguage.arabic, '아랍어'),
  TLang(TranslateLanguage.turkish, '튀르키예어'),
  TLang(TranslateLanguage.dutch, '네덜란드어'),
  TLang(TranslateLanguage.polish, '폴란드어'),
  TLang(TranslateLanguage.ukrainian, '우크라이나어'),
];

TLang tlangByCode(String code, [TLang? orElse]) =>
    kTranslateLangs.firstWhere((l) => l.code == code, orElse: () => orElse ?? kTranslateLangs.first);

final TLang kEnglish = tlangByCode('en');
final TLang kKorean = tlangByCode('ko');

/// 문서의 글자 인식 언어에서 원문 언어 기본값. 한국어·영어 문서는 영어를 먼저 보여 준다.
TLang defaultSourceFor(OcrLang o) => switch (o) {
      OcrLang.korean => kEnglish,
      OcrLang.chinese => tlangByCode('zh'),
      OcrLang.japanese => tlangByCode('ja'),
      OcrLang.devanagari => tlangByCode('hi'),
    };

/// 이 번역에 필요한 모델. 영어가 끼지 않은 쌍은 영어를 거쳐 번역하므로 영어 모델도 필요하다.
List<TLang> modelsNeeded(TLang src, TLang tgt) => [
      src,
      tgt,
      if (src.code != 'en' && tgt.code != 'en') kEnglish,
    ];

/// 기기 안 번역 (Google ML Kit). 모델은 앱 밖(Google Play 서비스)에 저장되고 한 언어에 약 30MB.
class TranslateService {
  static final _mgr = OnDeviceTranslatorModelManager();

  static Future<bool> isDownloaded(TLang l) async {
    try {
      return await _mgr.isModelDownloaded(l.code);
    } catch (_) {
      return false;
    }
  }

  /// 아직 없는 모델만 골라 돌려준다
  static Future<List<TLang>> missing(Iterable<TLang> need) async {
    final out = <TLang>[];
    for (final l in need.toSet()) {
      if (!await isDownloaded(l)) out.add(l);
    }
    return out;
  }

  /// 모바일 데이터로도 받는다 (Wi-Fi 전용으로 막지 않음). 성공하면 true.
  static Future<bool> download(TLang l) async {
    try {
      return await _mgr.downloadModel(l.code, isWifiRequired: false);
    } catch (_) {
      return false;
    }
  }

  static Future<bool> delete(TLang l) async {
    try {
      return await _mgr.deleteModel(l.code);
    } catch (_) {
      return false;
    }
  }

  /// 문단마다 번역한다. 긴 문단은 문장 끝에서 잘라 번역한 뒤 다시 잇는다.
  /// [onProgress] 는 (끝낸 문단 수, 전체 문단 수).
  static Future<List<String>> translate(List<String> paras, TLang src, TLang tgt,
      {void Function(int done, int total)? onProgress}) async {
    final t = OnDeviceTranslator(sourceLanguage: src.lang, targetLanguage: tgt.lang);
    final out = <String>[];
    try {
      for (var i = 0; i < paras.length; i++) {
        final parts = <String>[];
        for (final c in splitForTranslate(paras[i])) {
          parts.add((await t.translateText(c)).trim());
        }
        out.add(parts.join(tgt.noSpace ? '' : ' '));
        onProgress?.call(i + 1, paras.length);
      }
    } finally {
      await t.close();
    }
    return out;
  }

  // 마지막으로 고른 언어: 문서 저장 구조(doc.json)와 따로 앱 지원 폴더의 작은 파일에
  static Future<File> _prefsFile() async =>
      File('${(await getApplicationSupportDirectory()).path}/translate_prefs.json');

  static Future<TranslatePrefs> loadPrefs() async {
    try {
      final f = await _prefsFile();
      return TranslatePrefs.fromJson(await f.exists() ? await f.readAsString(encoding: utf8) : null);
    } catch (_) {
      return const TranslatePrefs();
    }
  }

  static Future<void> savePrefs(TranslatePrefs p) async {
    try {
      await (await _prefsFile()).writeAsString(p.toJson(), encoding: utf8);
    } catch (_) {}
  }
}
