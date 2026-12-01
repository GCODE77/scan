import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'vault_auth.dart';

/// 연락처를 저장할 수 있는 계정 하나. [name]·[type]이 null 이면 기기에만 저장.
class ContactAccount {
  ContactAccount(this.key, this.name, this.type, this.label);

  final String key;
  final String? name;
  final String? type;
  final String label;

  Map<String, Object?> toMap() => {'name': name, 'type': type};
}

/// 저장하려는 명함 내용 (칸별 값).
class ContactCard {
  ContactCard({
    this.name = '',
    this.company = '',
    this.dept = '',
    this.title = '',
    this.mobiles = const [],
    this.phones = const [],
    this.faxes = const [],
    this.emails = const [],
    this.address = '',
    this.webs = const [],
  });

  final String name, company, dept, title, address;
  final List<String> mobiles, phones, faxes, emails, webs;

  bool get isEmpty =>
      [name, company, dept, title, address].every((e) => e.trim().isEmpty) &&
      [mobiles, phones, faxes, emails, webs].every((l) => l.isEmpty);

  Map<String, Object?> toMap() => {
        'name': name,
        'company': company,
        'dept': dept,
        'title': title,
        'address': address,
        'mobiles': mobiles,
        'phones': phones,
        'faxes': faxes,
        'emails': emails,
        'webs': webs,
      };
}

enum SaveStatus { ok, partial, denied, permanentlyDenied, error }

class SaveOutcome {
  SaveOutcome(this.status, {this.saved = const [], this.failed = const []});

  final SaveStatus status;
  final List<String> saved; // 계정 key
  final List<String> failed;
}

/// 마지막으로 체크한 계정과 사진 체크를 기억한다.
class CardPrefs {
  CardPrefs({this.accountKeys = const [], this.photo = true});

  final List<String> accountKeys;
  final bool photo;

  static Future<File> _file() async => File('${(await getApplicationSupportDirectory()).path}/card_prefs.json');

  static Future<CardPrefs> load() async {
    try {
      final f = await _file();
      if (!await f.exists()) return CardPrefs();
      final j = jsonDecode(await f.readAsString(encoding: utf8)) as Map<String, dynamic>;
      return CardPrefs(
        accountKeys: [for (final k in (j['accounts'] as List? ?? const [])) k.toString()],
        photo: j['photo'] != false,
      );
    } catch (_) {
      return CardPrefs();
    }
  }

  Future<void> save() async {
    try {
      await (await _file()).writeAsString(jsonEncode({'accounts': accountKeys, 'photo': photo}), encoding: utf8);
    } catch (_) {}
  }
}

/// 네이티브 'bookscan/contacts' 채널. 오류는 던지지 않고 상태로 돌려준다.
class Contacts {
  static const _ch = MethodChannel('bookscan/contacts');

  static Future<bool> hasPermission() async {
    try {
      return (await _ch.invokeMethod<Map>('hasPermission'))?['granted'] == true;
    } catch (_) {
      return false;
    }
  }

  /// 시스템 권한 창을 띄운다 (앱 밖 창이므로 비밀폴더 잠금에서 제외).
  static Future<(bool granted, bool permanent)> requestPermission() async {
    try {
      final r = await VaultAuth.external(() => _ch.invokeMethod<Map>('requestPermission'));
      return (r?['granted'] == true, r?['permanent'] == true);
    } catch (_) {
      return (false, false);
    }
  }

  /// 계정 목록. 권한이 없거나 읽지 못하면 null.
  static Future<List<ContactAccount>?> listAccounts() async {
    try {
      final r = await _ch.invokeMethod<Map>('listAccounts');
      if (r == null || r['status'] != 'ok') return null;
      return [
        for (final a in (r['accounts'] as List))
          ContactAccount(
              (a as Map)['key'] as String, a['name'] as String?, a['type'] as String?, (a['label'] as String?) ?? '연락처 계정'),
      ];
    } catch (_) {
      return null;
    }
  }

  static Future<SaveOutcome> insert(List<ContactAccount> accounts, ContactCard card, Uint8List? photo) async {
    try {
      final r = await _ch.invokeMethod<Map>('insert', {
        'accounts': [for (final a in accounts) a.toMap()],
        'card': card.toMap(),
        'photo': photo,
      });
      final status = r?['status'];
      List<String> ls(Object? o) => [for (final e in (o as List? ?? const [])) e.toString()];
      return SaveOutcome(
        switch (status) {
          'ok' => SaveStatus.ok,
          'partial' => SaveStatus.partial,
          'denied' => SaveStatus.denied,
          _ => SaveStatus.error,
        },
        saved: ls(r?['saved']),
        failed: ls(r?['failed']),
      );
    } catch (_) {
      return SaveOutcome(SaveStatus.error);
    }
  }

  /// 권한 없이 연락처 앱의 새 연락처 화면으로 넘긴다. 열었으면 true.
  static Future<bool> insertIntent(ContactCard card) async {
    try {
      // 연락처 앱이 앞으로 나오면 이 앱은 잠시 배경이 된다. 그 신호가 올 때까지 '앱 밖 창' 표시를 유지한다.
      return await VaultAuth.external(() async {
        final r = await _ch.invokeMethod<Map>('insertIntent', {'card': card.toMap()});
        await Future<void>.delayed(const Duration(seconds: 3));
        return r?['status'] == 'ok';
      });
    } catch (_) {
      return false;
    }
  }
}
