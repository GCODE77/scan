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

const _keyboards = <CardField, TextInputType>{
  CardField.mobile: TextInputType.phone,
  CardField.phone: TextInputType.phone,
  CardField.fax: TextInputType.phone,
  CardField.email: TextInputType.emailAddress,
  CardField.web: TextInputType.url,
};

/// 명함 확인 화면 (15단계 개편).
///  - 맨 위에 큰 '연락처에 저장'·'보내기'(vCard 공유) 버튼
///  - 값이 있는 칸만 보이고, 빈 칸은 '칸 추가'로 꺼낸다
///  - 어느 칸에도 넣지 못한 줄은 아래 '배정 안 됨'에 모아 눌러서 칸을 정한다
///  - 사진 위 상자를 눌러도 칸을 바꿀 수 있다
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
  final _shown = <CardField>{};
  Size? _imgSize;
  int? _selected;
  bool _showPhoto = false;

  List<ContactAccount>? _accounts;
  final _checked = <String>{};
  bool _photo = true;
  CardPrefs _prefs = CardPrefs();
  bool _saving = false;
  bool _sending = false;

  bool get _busy => _saving || _sending;

  @override
  void initState() {
    super.initState();
    for (final f in _inputFields) {
      _ctrl[f]!.text = cardFieldText(f, _items);
      if (_ctrl[f]!.text.trim().isNotEmpty) _shown.add(f);
    }
    // 아무것도 못 읽었어도 이름·휴대폰 칸은 보인다
    if (_shown.isEmpty) _shown.addAll([CardField.name, CardField.mobile]);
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

  /// 계정 목록을 읽고, 체크가 비어 있으면 지난번 체크, 그것도 없으면 '휴대폰(기기)'을 체크해 둔다.
  Future<void> _loadAccounts() async {
    final list = await Contacts.listAccounts();
    if (!mounted || list == null) return;
    setState(() {
      _accounts = list;
      _checked.retainWhere((k) => list.any((a) => a.key == k));
      if (_checked.isEmpty) {
        _checked.addAll(list.where((a) => _prefs.accountKeys.contains(a.key)).map((a) => a.key));
      }
      if (_checked.isEmpty) {
        final local = list.where((a) => a.local).toList();
        _checked.add((local.isNotEmpty ? local.first : list.first).key);
      }
    });
  }

  @override
  void dispose() {
    for (final c in _ctrl.values) {
      c.dispose();
    }
    super.dispose();
  }

  // ───── 줄·조각 편집 ─────

  CardField? _lineField(int line) {
    for (final it in _items) {
      if (it.line == line && it.field != CardField.other) return it.field;
    }
    return null;
  }

  void _refreshField(CardField f) {
    if (f == CardField.other) return;
    _ctrl[f]!.text = cardFieldText(f, _items);
    if (_ctrl[f]!.text.trim().isNotEmpty) _shown.add(f);
  }

  /// 조각 하나를 다른 칸으로
  void _assign(CardItem it, CardField f) {
    final old = it.field;
    setState(() {
      it.field = f;
      _refreshField(old);
      _refreshField(f);
    });
  }

  /// 어느 칸에도 들어가지 않은 것들: 칸이 '넣지 않음'인 조각 + 조각이 하나도 없는 줄(꼬리표만 있는 줄 제외)
  List<CardItem> _unassigned() {
    final out = [for (final it in _items) if (it.field == CardField.other) it];
    for (var i = 0; i < widget.lines.length; i++) {
      final t = widget.lines[i].text.trim();
      if (t.isEmpty || _items.any((it) => it.line == i)) continue;
      if (isCardLabelOnly(t) || t.replaceAll(RegExp(r'[^0-9A-Za-z가-힣]'), '').length < 2) continue;
      final it = CardItem(i, t.replaceAll(RegExp(r'\s*\n\s*'), ' '), CardField.other, phone: normalizeKrPhone(t));
      _items.add(it);
      out.add(it);
    }
    return out;
  }

  Future<void> _pickField(List<CardItem> mine, {int? line}) async {
    if (mine.isEmpty) return;
    setState(() => _selected = line ?? mine.first.line);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheet) => StatefulBuilder(
        builder: (ctx, setSheet) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text('어느 칸에 넣을까요', style: Theme.of(ctx).textTheme.titleMedium),
              for (final it in mine) ...[
                const SizedBox(height: 12),
                Text(it.raw, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                Wrap(spacing: 6, runSpacing: 2, children: [
                  for (final f in [..._inputFields, CardField.other])
                    ChoiceChip(
                      label: Text(cardFieldLabels[f]!),
                      selected: it.field == f,
                      selectedColor: _fieldColors[f]!.withValues(alpha: .6),
                      onSelected: (_) {
                        setSheet(() {});
                        _assign(it, f);
                        if (mine.length == 1) Navigator.pop(sheet);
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

  Future<void> _editLine(int line) async {
    var mine = _items.where((i) => i.line == line).toList();
    if (mine.isEmpty) {
      final text = widget.lines[line].text.trim();
      if (text.isEmpty) return;
      final it = CardItem(line, text.replaceAll(RegExp(r'\s*\n\s*'), ' '), CardField.other, phone: normalizeKrPhone(text));
      _items.add(it);
      mine = [it];
    }
    await _pickField(mine, line: line);
  }

  // ───── 저장·보내기 ─────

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

  Future<void> _send() async {
    final card = _collect();
    if (card.isEmpty) {
      _snack('보낼 내용이 없습니다. 칸을 채워 주세요');
      return;
    }
    setState(() => _sending = true);
    try {
      final ok = await Contacts.shareVCard(card);
      if (!ok && mounted) _snack('보내기 창을 열지 못했습니다');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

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
      }
      // 권한을 방금 받았거나 목록을 아직 못 읽었으면 지금 읽는다. 체크는 자동으로 채워지므로 다시 누를 필요 없다.
      if (_accounts == null || _checked.isEmpty) await _loadAccounts();
      if (!mounted) return;
      final accounts = _accounts ?? [ContactAccount.deviceOnly];
      var chosen = [for (final a in accounts) if (_checked.contains(a.key)) a];
      if (chosen.isEmpty) chosen = [accounts.firstWhere((a) => a.local, orElse: () => accounts.first)];

      final out = await Contacts.insert(chosen, card, _photo ? widget.jpg : null);
      if (!mounted) return;
      final okLabels = [for (final a in chosen) if (out.saved.contains(a.key)) a.label];
      final badLabels = [for (final a in chosen) if (out.failed.contains(a.key)) a.label];
      switch (out.status) {
        case SaveStatus.ok:
          await CardPrefs(accountKeys: [for (final a in chosen) a.key], photo: _photo).save();
          if (!mounted) return;
          await _result(
            '연락처에 저장했습니다',
            '${okLabels.length}곳에 저장했습니다.\n${okLabels.map((l) => '· $l').join('\n')}'
                '${out.photoDropped ? '\n\n일부 계정은 사진 없이 저장했습니다.' : ''}',
          );
          if (mounted) Navigator.pop(context, CardResult.saved);
        case SaveStatus.partial:
          await CardPrefs(accountKeys: [for (final a in chosen) a.key], photo: _photo).save();
          // 이미 저장된 계정은 다시 저장하면 중복이 되므로 체크를 풀어 둔다
          setState(() => _checked.removeAll(out.saved));
          if (!mounted) return;
          await _result(
            '${chosen.length}곳 중 ${okLabels.length}곳에만 저장했습니다',
            '저장함:\n${okLabels.map((l) => '· $l').join('\n')}\n\n저장하지 못함:\n${badLabels.map((l) => '· $l').join('\n')}'
                '\n\n저장하지 못한 계정만 체크해 두었습니다. 다시 저장을 누르거나 그대로 나가도 됩니다.',
            detail: out.errors,
          );
        case SaveStatus.denied || SaveStatus.permanentlyDenied:
          await _askHandOff(card, permanent: false);
        case SaveStatus.error:
          await _askHandOff(card, permanent: false, failed: true, detail: out.errors);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _result(String title, String body, {List<String> detail = const []}) => showDialog<void>(
        context: context,
        builder: (d) => AlertDialog(
          title: Text(title),
          content: SingleChildScrollView(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(body, style: const TextStyle(height: 1.5)),
              if (detail.isNotEmpty)
                Theme(
                  data: Theme.of(d).copyWith(dividerColor: Colors.transparent),
                  child: ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: const Text('자세히', style: TextStyle(fontSize: 13, color: AppColors.muted)),
                    children: [SelectableText(detail.join('\n'), style: const TextStyle(fontSize: 11, color: AppColors.muted))],
                  ),
                ),
            ]),
          ),
          actions: [FilledButton(onPressed: () => Navigator.pop(d), child: const Text('확인'))],
        ),
      );

  /// 권한이 없거나 저장이 안 될 때: 한국어 안내와 '연락처 앱으로 넘기기'
  Future<void> _askHandOff(ContactCard card,
      {required bool permanent, bool failed = false, List<String> detail = const []}) async {
    final msg = failed
        ? '연락처에 바로 저장하지 못했습니다. 대신 연락처 앱으로 내용을 넘겨서 저장할 수 있습니다.'
        : permanent
            ? '연락처 권한이 꺼져 있어 바로 저장할 수 없습니다. 폰 설정의 앱 > 북스캔 > 권한에서 연락처를 허용하면 바로 저장됩니다.\n\n지금은 연락처 앱으로 내용을 넘겨서 저장할 수 있습니다.'
            : '연락처 권한을 허용하지 않아 바로 저장할 수 없습니다. 대신 연락처 앱으로 내용을 넘겨서 저장할 수 있습니다.';
    final go = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(failed ? '저장하지 못했습니다' : '연락처 앱으로 넘기기'),
        content: SingleChildScrollView(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(msg, style: const TextStyle(height: 1.5)),
            if (detail.isNotEmpty) ...[
              const SizedBox(height: 10),
              SelectableText(detail.join('\n'), style: const TextStyle(fontSize: 11, color: AppColors.muted)),
            ],
          ]),
        ),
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
      _snack('연락처 앱을 열지 못했습니다. 보내기로 파일을 만들어 저장해 보세요');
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

  Widget _bigButton({required IconData icon, required String label, required bool busy, VoidCallback? onTap, bool primary = true}) {
    final child = Column(mainAxisSize: MainAxisSize.min, children: [
      busy ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.5)) : Icon(icon, size: 28),
      const SizedBox(height: 6),
      Text(label, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
    ]);
    final style = ButtonStyle(
      minimumSize: const WidgetStatePropertyAll(Size.fromHeight(78)),
      shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
    );
    return primary
        ? FilledButton(style: style, onPressed: onTap, child: child)
        : FilledButton.tonal(style: style, onPressed: onTap, child: child);
  }

  @override
  Widget build(BuildContext context) {
    final seq = widget.total > 1;
    final hidden = [for (final f in _inputFields) if (!_shown.contains(f)) f];
    final loose = _unassigned();
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_busy) Navigator.pop(context, CardResult.cancelled);
      },
      child: Scaffold(
        backgroundColor: AppColors.bg,
        appBar: AppBar(
          title: Text(seq ? '명함 (${widget.position}/${widget.total})' : '명함'),
          actions: [
            if (seq)
              TextButton(
                onPressed: _busy ? null : () => Navigator.pop(context, CardResult.skipped),
                child: const Text('건너뛰기'),
              ),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
          children: [
            Row(children: [
              Expanded(
                child: _bigButton(
                    icon: Icons.person_add_alt_1_rounded,
                    label: '연락처에 저장',
                    busy: _saving,
                    onTap: _busy ? null : _save),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _bigButton(
                    icon: Icons.send_rounded, label: '보내기', busy: _sending, primary: false, onTap: _busy ? null : _send),
              ),
            ]),
            const SizedBox(height: 4),
            const Text('보내기: 연락처 파일(.vcf)로 카톡·문자 등에 보냅니다. 받는 사람이 눌러서 저장합니다.',
                style: TextStyle(color: AppColors.muted, fontSize: 12)),
            const SizedBox(height: 10),
            _saveArea(),
            const SizedBox(height: 14),
            for (final f in _inputFields)
              if (_shown.contains(f))
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: TextField(
                    controller: _ctrl[f],
                    minLines: 1,
                    maxLines: _multi.contains(f) ? 4 : 1,
                    keyboardType: _multi.contains(f) && f != CardField.address
                        ? TextInputType.multiline
                        : (_keyboards[f] ?? TextInputType.text),
                    decoration: InputDecoration(
                      labelText: cardFieldLabels[f],
                      isDense: true,
                      helperText: _multi.contains(f) && f != CardField.address && _ctrl[f]!.text.contains('\n')
                          ? '여러 개면 줄을 바꿔 적습니다'
                          : null,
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
            if (hidden.isNotEmpty)
              Wrap(spacing: 6, runSpacing: 0, children: [
                for (final f in hidden)
                  ActionChip(
                    avatar: const Icon(Icons.add, size: 16),
                    label: Text(cardFieldLabels[f]!),
                    onPressed: () => setState(() => _shown.add(f)),
                  ),
              ]),
            if (loose.isNotEmpty) ...[
              const SizedBox(height: 18),
              const Text('배정 안 됨', style: TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 2),
              const Text('눌러서 넣을 칸을 고르세요. 그대로 두면 저장하지 않습니다.',
                  style: TextStyle(color: AppColors.muted, fontSize: 12)),
              const SizedBox(height: 6),
              Wrap(spacing: 6, runSpacing: 4, children: [
                for (final it in loose)
                  ActionChip(
                    label: Text(it.raw, overflow: TextOverflow.ellipsis),
                    onPressed: () => _pickField([it]),
                  ),
              ]),
            ],
            const SizedBox(height: 18),
            InkWell(
              onTap: () => setState(() => _showPhoto = !_showPhoto),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(children: [
                  Icon(_showPhoto ? Icons.expand_less : Icons.expand_more, color: AppColors.muted),
                  const SizedBox(width: 4),
                  const Expanded(
                    child: Text('명함 사진에서 줄 확인하기 (줄을 누르면 칸을 바꿉니다)',
                        style: TextStyle(color: AppColors.muted, fontSize: 13)),
                  ),
                ]),
              ),
            ),
            if (_showPhoto) ClipRRect(borderRadius: BorderRadius.circular(8), child: _photoView()),
          ],
        ),
      ),
    );
  }

  Widget _saveArea() {
    final accounts = _accounts;
    return Container(
      decoration: BoxDecoration(color: AppColors.card, borderRadius: BorderRadius.circular(10)),
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 4, 16, 2),
          child: Text('저장할 곳', style: TextStyle(fontWeight: FontWeight.w700)),
        ),
        if (accounts == null)
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Text('처음 저장할 때 연락처 권한을 묻습니다. 허용하면 휴대폰에 바로 저장되고, 다음부터는 여기서 구글·삼성 같은 계정도 고를 수 있습니다.',
                style: TextStyle(color: AppColors.muted, fontSize: 13, height: 1.4)),
          )
        else
          for (final a in accounts)
            CheckboxListTile(
              dense: true,
              visualDensity: VisualDensity.compact,
              controlAffinity: ListTileControlAffinity.leading,
              value: _checked.contains(a.key),
              title: Text(a.label),
              onChanged: (v) => setState(() {
                v == true ? _checked.add(a.key) : _checked.remove(a.key);
              }),
            ),
        CheckboxListTile(
          dense: true,
          visualDensity: VisualDensity.compact,
          controlAffinity: ListTileControlAffinity.leading,
          value: _photo,
          title: const Text('명함 사진을 연락처 사진으로'),
          onChanged: (v) => setState(() => _photo = v == true),
        ),
      ]),
    );
  }
}
