import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'card_parse.dart';
import 'contacts_service.dart';
import 'theme.dart';

/// 명함 한 장을 확인하고 연락처로 저장한 결과.
enum CardResult { saved, skipped, cancelled }

const _fieldColors = <CardField, Color>{
  CardField.name: Color(0xFFFF8A65),
  CardField.company: Color(0xFFFFD54F),
  CardField.dept: Color(0xFFDCE775),
  CardField.title: Color(0xFFAED581),
  CardField.mobile: Color(0xFF4FE3C1),
  CardField.phone: Color(0xFF4DD0E1),
  CardField.fax: Color(0xFF4FC3F7),
  CardField.email: Color(0xFF9FA8DA),
  CardField.address: Color(0xFFCE93D8),
  CardField.web: Color(0xFFF48FB1),
  CardField.other: Color(0xFF8A93A6),
};

const _inputFields = [
  CardField.name,
  CardField.company,
  CardField.dept,
  CardField.title,
  CardField.mobile,
  CardField.phone,
  CardField.fax,
  CardField.email,
  CardField.address,
  CardField.web,
];

const _multi = {CardField.mobile, CardField.phone, CardField.fax, CardField.email, CardField.web, CardField.address};

/// 명함 확인 화면: 칸마다 고쳐 쓰고, 사진 위 줄을 눌러 칸을 바꾸고, 계정을 체크해 폰 연락처에 저장한다.
class CardScreen extends StatefulWidget {
  const CardScreen({super.key, required this.jpg, required this.lines, this.position = 1, this.total = 1});

  /// 명함 사진(페이지 이미지) 바이트와 그 위의 OCR 줄(같은 픽셀 좌표)
  final Uint8List jpg;
  final List<CardLine> lines;
  final int position;
  final int total;

  @override
  State<CardScreen> createState() => _CardScreenState();
}

class _CardScreenState extends State<CardScreen> {
  late final List<CardItem> _items = parseCard(widget.lines);
  final _ctrl = {for (final f in _inputFields) f: TextEditingController()};
  Size? _imgSize;
  int? _selected;

  List<ContactAccount>? _accounts;
  final _checked = <String>{};
  bool _photo = true;
  CardPrefs _prefs = CardPrefs();
  bool _saving = false;
  bool _accountsNote = false;

  @override
  void initState() {
    super.initState();
    for (final f in _inputFields) {
      _ctrl[f]!.text = cardFieldText(f, _items);
    }
    _init();
  }

  Future<void> _init() async {
    _prefs = await CardPrefs.load();
    if (mounted) setState(() => _photo = _prefs.photo);
    try {
      final img = await decodeImageFromList(widget.jpg);
      if (mounted) setState(() => _imgSize = Size(img.width.toDouble(), img.height.toDouble()));
      img.dispose();
    } catch (_) {}
    if (await Contacts.hasPermission()) await _loadAccounts();
  }

  Future<void> _loadAccounts() async {
    final list = await Contacts.listAccounts();
    if (!mounted || list == null) return;
    setState(() {
      _accounts = list;
      _checked
        ..clear()
        ..addAll(list.where((a) => _prefs.accountKeys.contains(a.key)).map((a) => a.key));
    });
  }

  @override
  void dispose() {
    for (final c in _ctrl.values) {
      c.dispose();
    }
    super.dispose();
  }

  // ───── 줄 편집 ─────

  CardField? _lineField(int line) {
    for (final it in _items) {
      if (it.line == line && it.field != CardField.other) return it.field;
    }
    return null;
  }

  void _refreshField(CardField f) {
    if (f == CardField.other) return;
    _ctrl[f]!.text = cardFieldText(f, _items);
  }

  Future<void> _editLine(int line) async {
    setState(() => _selected = line);
    var mine = _items.where((i) => i.line == line).toList();
    if (mine.isEmpty) {
      // 분류에서 빠진 줄: 줄 전체를 한 조각으로 만들어 칸을 정하게 한다
      final text = widget.lines[line].text.trim();
      if (text.isEmpty) return;
      final it = CardItem(line, text, CardField.other, phone: normalizeKrPhone(text));
      _items.add(it);
      mine = [it];
    }
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheet) => StatefulBuilder(
        builder: (ctx, setSheet) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text('이 줄을 어느 칸에 넣을까요', style: Theme.of(ctx).textTheme.titleMedium),
              const SizedBox(height: 4),
              for (final it in mine) ...[
                const SizedBox(height: 10),
                Text(it.raw, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                Wrap(spacing: 6, runSpacing: 2, children: [
                  for (final f in [..._inputFields, CardField.other])
                    ChoiceChip(
                      label: Text(cardFieldLabels[f]!),
                      selected: it.field == f,
                      selectedColor: _fieldColors[f]!.withValues(alpha: .6),
                      onSelected: (_) {
                        final old = it.field;
                        setSheet(() => it.field = f);
                        setState(() {
                          _refreshField(old);
                          _refreshField(f);
                        });
                      },
                    ),
                ]),
              ],
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton(onPressed: () => Navigator.pop(sheet), child: const Text('확인')),
              ),
            ]),
          ),
        ),
      ),
    );
    if (mounted) setState(() => _selected = null);
  }

  // ───── 저장 ─────

  List<String> _list(CardField f) => [
        for (final v in _ctrl[f]!.text.split(RegExp(r'[\n;,]')))
          if (v.trim().isNotEmpty) (isPhoneField(f) ? (normalizeKrPhone(v) ?? v.trim()) : v.trim()),
      ];

  ContactCard _collect() => ContactCard(
        name: _ctrl[CardField.name]!.text.trim(),
        company: _ctrl[CardField.company]!.text.trim(),
        dept: _ctrl[CardField.dept]!.text.trim(),
        title: _ctrl[CardField.title]!.text.trim(),
        address: _ctrl[CardField.address]!.text.trim().replaceAll(RegExp(r'\s*\n\s*'), ' '),
        mobiles: _list(CardField.mobile),
        phones: _list(CardField.phone),
        faxes: _list(CardField.fax),
        emails: _list(CardField.email),
        webs: _list(CardField.web),
      );

  void _snack(String m) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  Future<void> _save() async {
    final card = _collect();
    if (card.isEmpty) {
      _snack('저장할 내용이 없습니다. 칸을 채워 주세요');
      return;
    }
    setState(() => _saving = true);
    try {
      if (!await Contacts.hasPermission()) {
        final (granted, permanent) = await Contacts.requestPermission();
        if (!granted) {
          if (mounted) await _askHandOff(card, permanent: permanent);
          return;
        }
        await _loadAccounts();
        if (_checked.isEmpty) {
          if (mounted) {
            setState(() => _accountsNote = true);
            _snack('저장할 계정을 고른 뒤 저장을 다시 눌러 주세요');
          }
          return;
        }
      }
      final chosen = [for (final a in _accounts ?? const <ContactAccount>[]) if (_checked.contains(a.key)) a];
      if (chosen.isEmpty) {
        setState(() => _accountsNote = true);
        _snack('저장할 계정을 하나 이상 골라 주세요');
        return;
      }
      final out = await Contacts.insert(chosen, card, _photo ? widget.jpg : null);
      if (!mounted) return;
      switch (out.status) {
        case SaveStatus.ok:
          await CardPrefs(accountKeys: _checked.toList(), photo: _photo).save();
          if (!mounted) return;
          _snack(chosen.length == 1 ? '연락처에 저장했습니다' : '연락처 ${chosen.length}곳에 저장했습니다');
          Navigator.pop(context, CardResult.saved);
        case SaveStatus.partial:
          final okLabels = [for (final a in chosen) if (out.saved.contains(a.key)) a.label];
          final badLabels = [for (final a in chosen) if (out.failed.contains(a.key)) a.label];
          // 이미 저장된 계정은 다시 저장하면 중복이 되므로 체크를 풀어 둔다
          setState(() => _checked.removeAll(out.saved));
          await showDialog<void>(
            context: context,
            builder: (d) => AlertDialog(
              title: const Text('일부만 저장했습니다'),
              content: Text('저장함: ${okLabels.join(', ')}\n저장하지 못함: ${badLabels.join(', ')}\n\n저장하지 못한 계정만 남겨 두었습니다. 다시 저장을 눌러 보세요.'),
              actions: [FilledButton(onPressed: () => Navigator.pop(d), child: const Text('확인'))],
            ),
          );
        case SaveStatus.denied || SaveStatus.permanentlyDenied:
          await _askHandOff(card, permanent: false);
        case SaveStatus.error:
          await _askHandOff(card, permanent: false, failed: true);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// 권한이 없거나 저장이 안 될 때: 한국어 안내와 '연락처 앱으로 넘기기'
  Future<void> _askHandOff(ContactCard card, {required bool permanent, bool failed = false}) async {
    final msg = failed
        ? '연락처에 바로 저장하지 못했습니다. 대신 연락처 앱으로 내용을 넘겨서 저장할 수 있습니다.'
        : permanent
            ? '연락처 권한이 꺼져 있어 바로 저장할 수 없습니다. 폰 설정의 앱 > 북스캔 > 권한에서 연락처를 허용하면 바로 저장됩니다.\n\n지금은 연락처 앱으로 내용을 넘겨서 저장할 수 있습니다.'
            : '연락처 권한을 허용하지 않아 바로 저장할 수 없습니다. 대신 연락처 앱으로 내용을 넘겨서 저장할 수 있습니다.';
    final go = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('연락처 앱으로 넘기기'),
        content: Text(msg, style: const TextStyle(height: 1.5)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('취소')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('넘기기')),
        ],
      ),
    );
    if (go != true || !mounted) return;
    final ok = await Contacts.insertIntent(card);
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context, CardResult.saved);
    } else {
      _snack('연락처 앱을 열지 못했습니다. 내용을 복사해서 직접 저장해 주세요');
    }
  }

  // ───── 화면 ─────

  Widget _photoView() {
    final size = _imgSize;
    if (size == null) return const SizedBox(height: 120, child: Center(child: CircularProgressIndicator()));
    return LayoutBuilder(builder: (context, c) {
      final w = c.maxWidth;
      final scale = w / size.width;
      final h = size.height * scale;
      return Stack(children: [
        SizedBox(width: w, height: h, child: Image.memory(widget.jpg, fit: BoxFit.fill, gaplessPlayback: true)),
        for (var i = 0; i < widget.lines.length; i++)
          Builder(builder: (_) {
            final l = widget.lines[i];
            final f = _lineField(i);
            final color = _fieldColors[f ?? CardField.other]!;
            final sel = _selected == i;
            final r = Rect.fromLTRB(l.left * scale, l.top * scale, l.right * scale, l.bottom * scale).inflate(2);
            return Positioned(
              left: r.left,
              top: r.top,
              width: r.width,
              height: r.height < 18 ? 18 : r.height,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _editLine(i),
                child: Container(
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: sel ? .5 : (f == null ? .08 : .25)),
                    border: Border.all(color: color, width: sel ? 2.5 : 1.5),
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
              ),
            );
          }),
      ]);
    });
  }

  @override
  Widget build(BuildContext context) {
    final seq = widget.total > 1;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_saving) Navigator.pop(context, CardResult.cancelled);
      },
      child: Scaffold(
        backgroundColor: AppColors.bg,
        appBar: AppBar(
          title: Text(seq ? '명함 → 연락처 (${widget.position}/${widget.total})' : '명함 → 연락처'),
          actions: [
            if (seq)
              TextButton(
                onPressed: _saving ? null : () => Navigator.pop(context, CardResult.skipped),
                child: const Text('건너뛰기'),
              ),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          children: [
            ClipRRect(borderRadius: BorderRadius.circular(8), child: _photoView()),
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Text('사진 위의 줄을 누르면 넣을 칸을 바꿀 수 있습니다. 색이 칸을 뜻합니다.',
                  style: TextStyle(color: AppColors.muted, fontSize: 13)),
            ),
            for (final f in _inputFields)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: TextField(
                  controller: _ctrl[f],
                  minLines: 1,
                  maxLines: _multi.contains(f) ? 4 : 1,
                  decoration: InputDecoration(
                    labelText: cardFieldLabels[f],
                    helperText: _multi.contains(f) && f != CardField.address ? '여러 개면 줄을 바꿔 적습니다' : null,
                    prefixIcon: Padding(
                      padding: const EdgeInsets.all(14),
                      child: DecoratedBox(
                          decoration: BoxDecoration(color: _fieldColors[f], shape: BoxShape.circle),
                          child: const SizedBox(width: 10, height: 10)),
                    ),
                    border: const OutlineInputBorder(),
                  ),
                ),
              ),
            const SizedBox(height: 6),
            _saveArea(),
            const SizedBox(height: 14),
            FilledButton.icon(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
              onPressed: _saving ? null : _save,
              icon: _saving
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.person_add_alt_1_rounded),
              label: const Text('연락처에 저장', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _saveArea() {
    final accounts = _accounts;
    return Container(
      decoration: BoxDecoration(color: AppColors.card, borderRadius: BorderRadius.circular(10)),
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 4, 16, 2),
          child: Text('저장할 계정', style: TextStyle(fontWeight: FontWeight.w700)),
        ),
        if (accounts == null)
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Text('저장을 누르면 연락처 권한을 묻고, 허용하면 폰에 등록된 계정 목록이 나옵니다. 체크한 모든 계정에 저장됩니다.',
                style: TextStyle(color: AppColors.muted, fontSize: 13, height: 1.4)),
          )
        else ...[
          for (final a in accounts)
            CheckboxListTile(
              dense: true,
              controlAffinity: ListTileControlAffinity.leading,
              value: _checked.contains(a.key),
              title: Text(a.label),
              onChanged: (v) => setState(() {
                v == true ? _checked.add(a.key) : _checked.remove(a.key);
              }),
            ),
          if (_accountsNote && _checked.isEmpty)
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 2, 16, 6),
              child: Text('하나 이상 체크해 주세요', style: TextStyle(color: Colors.orangeAccent, fontSize: 13)),
            ),
        ],
        const Divider(height: 8),
        CheckboxListTile(
          dense: true,
          controlAffinity: ListTileControlAffinity.leading,
          value: _photo,
          title: const Text('명함 사진을 연락처 사진으로'),
          onChanged: (v) => setState(() => _photo = v == true),
        ),
      ]),
    );
  }
}
