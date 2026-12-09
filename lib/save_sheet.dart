import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';

import 'layout_calc.dart';
import 'layout_pdf.dart';
import 'layout_render.dart';
import 'ocr.dart';
import 'output_calc.dart';
import 'package:printing/printing.dart';
import 'watermark_render.dart';
import 'text_export.dart';
import 'table_calc.dart';
import 'xlsx_writer.dart';
import 'pdf_crypt.dart';
import 'scanner.dart';
import 'theme.dart';
import 'vault_auth.dart';

enum SaveFormat { pdf, jpg, png, txt, docx, xlsx, longImage }

enum SaveQuality { high, standard, small }

/// 페이지를 놓는 방식: 기본(페이지마다 한 장), 콜라주(A4 한 장에 여러 페이지), ID 카드(앞·뒤를 실제 크기로)
enum PageLayout { normal, collage, idCard }

/// card: 파일을 만들지 않고 현재 페이지로 명함 연락처 저장 화면(card_screen)을 연다.
enum SaveTarget { device, gallery, share, print, card }

const _formatInfo = {
  SaveFormat.pdf: (Icons.picture_as_pdf_rounded, 'PDF', '문서 한 개로'),
  SaveFormat.jpg: (Icons.image_rounded, 'JPG', '페이지별 사진'),
  SaveFormat.png: (Icons.photo_rounded, 'PNG', '무손실 사진'),
  SaveFormat.txt: (Icons.notes_rounded, 'TXT', '인식된 글자'),
  SaveFormat.docx: (Icons.description_rounded, 'DOCX', '워드로 편집'),
  SaveFormat.xlsx: (Icons.table_chart_rounded, 'Excel', '표 (단순한 것만)'),
  SaveFormat.longImage: (Icons.view_day_rounded, '긴 사진', '한 장으로 이어붙임'),
};

const _qualityInfo = {
  SaveQuality.high: ('고화질', null, 95),
  SaveQuality.standard: ('표준', 2200, 85),
  SaveQuality.small: ('작게', 1400, 72),
};

class SaveOptions {
  String name = '';
  /// 여러 형식을 한 번에 저장할 수 있다 (최소 1개)
  Set<SaveFormat> formats = {SaveFormat.pdf};
  SaveQuality quality = SaveQuality.high;
  bool a4 = false;
  bool searchable = true;
  bool onlySelected = true;

  /// 배치. 콜라주는 PDF·JPG, ID 카드는 PDF만 만든다. 기억해 두지 않는 한 번짜리 선택.
  PageLayout layout = PageLayout.normal;
  int collageN = 4;

  /// 파일이 여러 개일 때 ZIP 하나로 묶기
  bool zip = false;

  /// 선택 기능 (기본 끔)
  bool pageNumbers = false;
  String? watermark; // 비어 있으면 없음
  String? password; // 비어 있으면 암호 없음

  /// ZIP 암호 (비어 있으면 암호 없는 ZIP)
  String? zipPassword;

  /// TXT·DOCX 에 문서 메모와 페이지 메모를 넣을지 (메모가 있을 때만 의미가 있다)
  bool includeMemo = true;
  String docMemo = '';
}

/// 지난번에 쓴 저장 설정을 기억해 다음에 기본값으로 쓴다 (암호·워터마크는 기억하지 않는다).
class _SavePrefs {
  static Future<File> _file() async =>
      File('${(await getApplicationSupportDirectory()).path}/save_prefs.json');

  static Future<void> load(SaveOptions o) async {
    try {
      final f = await _file();
      if (!await f.exists()) return;
      final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      final fm = {
        for (final n in (j['formats'] as List? ?? []).cast<String>())
          ...SaveFormat.values.where((v) => v.name == n),
      };
      if (fm.isNotEmpty) o.formats = fm;
      o.quality = SaveQuality.values.firstWhere((v) => v.name == j['quality'], orElse: () => o.quality);
      o.a4 = j['a4'] == true;
      o.searchable = j['searchable'] != false;
      o.pageNumbers = j['pageNumbers'] == true;
      o.zip = j['zip'] == true;
    } catch (_) {}
  }

  static Future<void> save(SaveOptions o) async {
    try {
      await (await _file()).writeAsString(jsonEncode({
        'formats': [for (final f in o.formats) f.name],
        'quality': o.quality.name,
        'a4': o.a4,
        'searchable': o.searchable,
        'pageNumbers': o.pageNumbers,
        'zip': o.zip,
      }));
    } catch (_) {}
  }
}

/// 저장 옵션 시트. 고른 옵션과 저장 방법을 돌려준다.
Future<(SaveOptions, SaveTarget)?> showSaveSheet(
    BuildContext context, List<ScanPage> pages, Set<ScanPage> selectedPages, String docName,
    {String docMemo = ''}) async {
  final total = pages.length, selected = selectedPages.length;
  final o = SaveOptions()
    // 파일 이름에 쓸 수 없는 글자는 바꾼다
    ..name = safeFileName(docName)
    ..onlySelected = selected > 0
    ..docMemo = docMemo;
  await _SavePrefs.load(o);
  if (!context.mounted) return null;
  final nameCtl = TextEditingController(text: o.name);
  final pwCtl = TextEditingController(), zipPwCtl = TextEditingController(), wmCtl = TextEditingController(text: '사본');
  var usePw = false, useWm = false;

  // 예상 용량: 가운데쯤 크기의 페이지 한 장을 화질 단계마다 실제로 인코딩해 보고 전체로 늘린다 (시트는 바로 열린다)
  final probe = ValueNotifier<Map<String, int>?>(null);
  if (pages.isNotEmpty) {
    final bySize = [...pages]..sort((a, b) => a.jpg.length.compareTo(b.jpg.length));
    compute(probeSizes, (
      bySize[bySize.length ~/ 2].jpg,
      [for (final q in SaveQuality.values) (_qualityInfo[q]!.$2, _qualityInfo[q]!.$3)],
    )).then((m) => probe.value = m, onError: (_) {});
  }

  return showModalBottomSheet<(SaveOptions, SaveTarget)>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (sheet) => ValueListenableBuilder<Map<String, int>?>(
        valueListenable: probe,
        builder: (_, pr, _) => StatefulBuilder(builder: (sheet, set) {
      final hasPdf = o.formats.contains(SaveFormat.pdf);
      const imageFormats = {SaveFormat.jpg, SaveFormat.png, SaveFormat.longImage};
      final hasImage = o.formats.any(imageFormats.contains);
      final count = o.onlySelected ? selected : total;
      // ZIP 스위치가 보이는 경우: 파일이 여러 개가 될 때
      final zipVisible = o.formats.length > 1 ||
          (count > 1 && (o.formats.contains(SaveFormat.jpg) || o.formats.contains(SaveFormat.png)));
      // ZIP으로 묶으면 사진이 아니라 파일 하나라서 갤러리가 아니라 저장 창으로 간다
      final imagesOnly = !(o.zip && zipVisible) && o.formats.every(imageFormats.contains);

      // ── 예상 용량 ──
      final picked = o.onlySelected && selected > 0 ? [for (final p in pages) if (selectedPages.contains(p)) p] : pages;
      final isLayout = o.layout != PageLayout.normal;
      // ID 카드는 앞의 2장(앞면·뒷면)만 쓴다
      final targets = o.layout == PageLayout.idCard && picked.length > 2 ? picked.take(2).toList() : picked;
      final visibleFormats = switch (o.layout) {
        PageLayout.normal => SaveFormat.values,
        PageLayout.collage => const [SaveFormat.pdf, SaveFormat.jpg],
        PageLayout.idCard => const [SaveFormat.pdf],
      };
      String? layoutHint;
      var cropWarn = false;
      if (o.layout == PageLayout.collage) {
        final sheets = collageChunks(targets.length, o.collageN).length;
        layoutHint = '${o.collageN}장씩 A4 한 장에 모아요 (A4 $sheets장)';
      } else if (o.layout == PageLayout.idCard) {
        layoutHint = '앞면·뒷면을 실제 크기(85.6×54mm)로 A4에 놓아요. 100%로 인쇄하세요'
            '${picked.length > 2 ? ' · 앞의 2페이지만 써요' : picked.length == 1 ? ' · 앞면만 나와요' : ''}';
        final boxes = idCardBoxes();
        for (var i = 0; i < targets.length && i < 2; i++) {
          final d = _jpegSize(targets[i].jpg);
          if (d != null && idCardFit(d.$1, d.$2, boxes[i]).needsCrop) cropWarn = true;
        }
      }
      final est = _SizeEstimate(pr, targets, o);
      final ocrPending = targets.any((p) => p.ocr == null);
      String sizeLabel(SaveFormat f) {
        final b = est.bytes(f, o.quality);
        if (b == null) return '계산 중…';
        // 글자 인식이 덜 끝났으면 TXT·DOCX는 더 커질 수 있다
        final more = ocrPending && (f == SaveFormat.txt || f == SaveFormat.docx || f == SaveFormat.xlsx);
        return '약 ${_fmtSize(b)}${more ? '+' : ''}';
      }

      /// 이 화질로 고른 형식을 모두 저장할 때의 합계
      int? totalAt(SaveQuality q) {
        var sum = 0;
        for (final f in o.formats) {
          final b = est.bytes(f, q);
          if (b == null) return null;
          sum += b;
        }
        return sum;
      }
      void go(SaveTarget t) {
        if (!zipVisible) o.zip = false; // 안 보이는 ZIP 설정(지난 설정)이 남아 동작을 바꾸지 않게
        o.name = nameCtl.text.trim().isEmpty ? o.name : safeFileName(nameCtl.text, fallback: o.name);
        o.password = normalizePassword(usePw, pwCtl.text);
        o.zipPassword = o.zip && zipVisible ? normalizePassword(true, zipPwCtl.text) : null;
        o.watermark = o.layout == PageLayout.normal ? normalizeWatermark(useWm, wmCtl.text) : null;
        _applyLayoutFormats(o);
        if (o.layout == PageLayout.normal) _SavePrefs.save(o);
        Navigator.pop(sheet, (o, t));
      }

      return Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(sheet).viewInsets.bottom),
        child: Container(
          decoration: const BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
          ),
          child: SafeArea(
            top: false,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(22, 12, 22, 20),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Center(
                  child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                          color: Colors.white24, borderRadius: BorderRadius.circular(2))),
                ),
                const SizedBox(height: 18),
                Text('저장하기', style: Theme.of(sheet).textTheme.titleLarge),
                const SizedBox(height: 4),
                Text('${isLayout ? targets.length : count}페이지', style: const TextStyle(color: AppColors.muted)),
                const SizedBox(height: 20),
                TextField(
                  controller: nameCtl,
                  decoration: const InputDecoration(
                      labelText: '파일 이름', prefixIcon: Icon(Icons.edit_outlined)),
                ),
                const SizedBox(height: 22),
                const _Label('배치'),
                SegmentedButton<PageLayout>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: PageLayout.normal, label: Text('기본')),
                    ButtonSegment(value: PageLayout.collage, label: Text('콜라주')),
                    ButtonSegment(value: PageLayout.idCard, label: Text('ID 카드')),
                  ],
                  selected: {o.layout},
                  onSelectionChanged: (v) => set(() {
                    o.layout = v.first;
                    _applyLayoutFormats(o);
                  }),
                ),
                if (o.layout == PageLayout.collage)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Wrap(spacing: 8, children: [
                      for (final n in kCollageCounts)
                        ChoiceChip(
                          label: Text('$n장'),
                          selected: o.collageN == n,
                          onSelected: (_) => set(() => o.collageN = n),
                        ),
                    ]),
                  ),
                if (layoutHint != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(layoutHint, style: const TextStyle(color: AppColors.muted, fontSize: 12.5)),
                  ),
                if (cropWarn)
                  const Padding(
                    padding: EdgeInsets.only(top: 6),
                    child: Text('사진이 카드와 비율이 달라요. 카드 크기로 인쇄하려면 영역 자르기로 카드만 남기세요',
                        style: TextStyle(color: AppColors.accent, fontSize: 12.5, fontWeight: FontWeight.w700)),
                  ),
                const SizedBox(height: 22),
                const _Label('형식 (여러 개 선택 가능)'),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final f in visibleFormats)
                    SizedBox(
                      width: (MediaQuery.of(sheet).size.width - 44 - 16) / 3,
                      child: _FormatCard(
                        info: _formatInfo[f]!,
                        size: sizeLabel(f),
                        selected: o.formats.contains(f),
                        // 마지막 하나는 끌 수 없다
                        onTap: () => set(() {
                          if (!o.formats.remove(f) || o.formats.isEmpty) o.formats.add(f);
                        }),
                      ),
                    ),
                ]),
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Builder(builder: (_) {
                    final t = totalAt(o.quality);
                    return Text(
                        t == null
                            ? '예상 용량 계산 중…'
                            : '${o.formats.length}개 형식 합계 약 ${_fmtSize(t)}${o.zip && zipVisible ? ' (ZIP으로 묶으면 조금 더 작아져요)' : ''}',
                        style: const TextStyle(color: AppColors.accent, fontSize: 13, fontWeight: FontWeight.w700));
                  }),
                ),
                if (o.formats.contains(SaveFormat.xlsx))
                  const Padding(
                    padding: EdgeInsets.only(top: 6),
                    child: Text('Excel(표): 단순한 표만 잘 됩니다. 페이지마다 시트 한 장이에요',
                        style: TextStyle(color: AppColors.muted, fontSize: 12.5)),
                  ),
                if ((o.formats.contains(SaveFormat.txt) || o.formats.contains(SaveFormat.docx)) &&
                    hasAnyMemo(o.docMemo, _exportPages(targets)))
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('메모 포함'),
                    subtitle: const Text('TXT·DOCX에 문서·페이지 메모를 함께',
                        style: TextStyle(color: AppColors.muted)),
                    value: o.includeMemo,
                    onChanged: (v) => set(() => o.includeMemo = v),
                  ),
                if (o.formats.any((f) => f != SaveFormat.txt && f != SaveFormat.docx && f != SaveFormat.xlsx)) ...[
                  const SizedBox(height: 22),
                  const _Label('화질'),
                  SegmentedButton<SaveQuality>(
                    showSelectedIcon: false,
                    segments: [
                      for (final q in SaveQuality.values)
                        ButtonSegment(
                          value: q,
                          label: Column(mainAxisSize: MainAxisSize.min, children: [
                            Text(_qualityInfo[q]!.$1),
                            Text(totalAt(q) == null ? '…' : '약 ${_fmtSize(totalAt(q)!)}',
                                style: const TextStyle(fontSize: 10.5, color: AppColors.muted)),
                          ]),
                        ),
                    ],
                    selected: {o.quality},
                    onSelectionChanged: (v) => set(() => o.quality = v.first),
                  ),
                ],
                if (hasPdf && !isLayout) ...[
                  const SizedBox(height: 12),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('글자 검색 가능 (OCR)'),
                    subtitle: const Text('PDF에서 검색·복사할 수 있게',
                        style: TextStyle(color: AppColors.muted)),
                    value: o.searchable,
                    onChanged: (v) => set(() => o.searchable = v),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('A4 크기로 맞춤'),
                    subtitle: const Text('끄면 페이지 비율 그대로',
                        style: TextStyle(color: AppColors.muted)),
                    value: o.a4,
                    onChanged: (v) => set(() => o.a4 = v),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('페이지 번호'),
                    subtitle: const Text('아래 가운데에 1 / N', style: TextStyle(color: AppColors.muted)),
                    value: o.pageNumbers,
                    onChanged: (v) => set(() => o.pageNumbers = v),
                  ),
                ],
                if (hasPdf) ...[
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('암호 걸기'),
                    subtitle: const Text('열 때 암호를 물어요 (영문·숫자)', style: TextStyle(color: AppColors.muted)),
                    value: usePw,
                    onChanged: (v) => set(() => usePw = v),
                  ),
                  if (usePw)
                    TextField(
                      controller: pwCtl,
                      obscureText: true,
                      keyboardType: TextInputType.visiblePassword,
                      inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[\x21-\x7E]'))],
                      decoration: const InputDecoration(
                          labelText: '암호 (영문·숫자·기호)', prefixIcon: Icon(Icons.lock_outline_rounded)),
                    ),
                ],
                if ((hasPdf || hasImage) && !isLayout) ...[
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('워터마크'),
                    subtitle: Text(hasImage ? '페이지 가운데 흐린 글자 (PDF·사진)' : '페이지 가운데 흐린 글자',
                        style: const TextStyle(color: AppColors.muted)),
                    value: useWm,
                    onChanged: (v) => set(() => useWm = v),
                  ),
                  if (useWm)
                    TextField(
                      controller: wmCtl,
                      decoration: const InputDecoration(
                          labelText: '워터마크 글자', prefixIcon: Icon(Icons.water_drop_outlined)),
                    ),
                ],
                if (zipVisible)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('ZIP 하나로 묶기'),
                    subtitle: const Text('파일이 여러 개일 때 한 파일로', style: TextStyle(color: AppColors.muted)),
                    value: o.zip,
                    onChanged: (v) => set(() => o.zip = v),
                  ),
                if (zipVisible && o.zip)
                  TextField(
                    controller: zipPwCtl,
                    obscureText: true,
                    keyboardType: TextInputType.visiblePassword,
                    inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[!-~]'))],
                    decoration: const InputDecoration(
                        labelText: 'ZIP 암호 (비우면 암호 없음)',
                        helperText: '영문·숫자·기호. 윈도우 기본 압축 풀기로는 안 열릴 수 있어요',
                        prefixIcon: Icon(Icons.lock_outline_rounded)),
                  ),
                if (selected > 0 && selected < total)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text('선택한 $selected페이지만'),
                    value: o.onlySelected,
                    onChanged: (v) => set(() => o.onlySelected = v),
                  ),
                const SizedBox(height: 22),
                if (o.formats.length > 1 && !imagesOnly && !o.zip)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 10),
                    child: Text('사진은 갤러리에, PDF·TXT는 저장 위치를 물어보고 저장해요',
                        style: TextStyle(color: AppColors.muted, fontSize: 12)),
                  ),
                Row(children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.print_rounded),
                      label: const Text('인쇄'),
                      onPressed: () => go(SaveTarget.print),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.contact_page_outlined),
                      label: const FittedBox(child: Text('명함으로 내 폰에 저장')),
                      // 파일 설정은 쓰지 않으므로 설정 저장 없이 바로 닫는다
                      onPressed: () => Navigator.pop(sheet, (o, SaveTarget.card)),
                    ),
                  ),
                ]),
                const SizedBox(height: 10),
                Row(children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.ios_share_rounded),
                      label: const Text('공유'),
                      onPressed: () => go(SaveTarget.share),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: FilledButton.icon(
                      icon: Icon(imagesOnly ? Icons.photo_library_rounded : Icons.download_rounded),
                      label: Text(o.formats.length > 1
                          ? '${o.formats.length}개 형식 저장'
                          : imagesOnly
                              ? '갤러리에 저장'
                              : '기기에 저장'),
                      onPressed: () => go(imagesOnly ? SaveTarget.gallery : SaveTarget.device),
                    ),
                  ),
                ]),
              ]),
            ),
          ),
        ),
      );
    })),
  );
}

class _Label extends StatelessWidget {
  const _Label(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Text(text,
            style: const TextStyle(
                color: AppColors.muted, fontSize: 13, fontWeight: FontWeight.w600, letterSpacing: .5)),
      );
}

class _FormatCard extends StatelessWidget {
  const _FormatCard({required this.info, required this.selected, required this.onTap, this.size});

  final (IconData, String, String) info;

  /// 예상 용량 (예: '약 3.2 MB')
  final String? size;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(vertical: 14),
        decoration: BoxDecoration(
          color: selected ? AppColors.accent.withValues(alpha: .14) : AppColors.card,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: selected ? AppColors.accent : Colors.white10, width: 1.5),
        ),
        child: Column(children: [
          Icon(info.$1, color: selected ? AppColors.accent : Colors.white70, size: 28),
          const SizedBox(height: 6),
          Text(info.$2, style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 2),
          Text(info.$3, style: const TextStyle(color: AppColors.muted, fontSize: 10.5)),
          if (size != null) ...[
            const SizedBox(height: 4),
            Text(size!,
                style: TextStyle(
                    color: selected ? AppColors.accent : Colors.white70, fontSize: 12, fontWeight: FontWeight.w700)),
          ],
        ]),
      ),
    );
  }
}

// ───────────────────────── 실제 저장 ─────────────────────────

/// 옵션대로 파일을 만들어 저장·공유한다. 사용자에게 보여줄 결과 문장을 돌려준다 (취소면 null).
/// 형식을 여러 개 고르면 한 번에 모두 만든다.
Future<String?> runSave(List<ScanPage> pages, SaveOptions o, SaveTarget target) async {
  final (_, maxSide, quality) = _qualityInfo[o.quality]!;
  _applyLayoutFormats(o);
  if (o.layout == PageLayout.idCard && pages.length > 2) pages = pages.take(2).toList();

  // 인쇄: 저장 설정을 따르되 암호만 빼고 PDF 한 개를 만들어 인쇄 창으로 보낸다
  if (target == SaveTarget.print) {
    final ps = toPrintSettings(
        a4: o.a4, pageNumbers: o.pageNumbers, watermark: o.watermark, searchable: o.searchable);
    final po = SaveOptions()
      ..name = o.name
      ..quality = o.quality
      ..a4 = ps.a4
      ..pageNumbers = ps.pageNumbers
      ..watermark = ps.watermark
      ..searchable = ps.searchable
      ..password = ps.password
      ..layout = o.layout
      ..collageN = o.collageN;
    final pdf = o.layout == PageLayout.normal
        ? await _buildPdf(pages, po, maxSide, quality)
        : await _buildLayoutPdf(pages, po, maxSide, quality);
    await VaultAuth.external(() => Printing.layoutPdf(name: o.name, onLayout: (_) async => pdf));
    return null;
  }

  // 사진 워터마크: 켰을 때만 페이지 사진을 새로 만든다 (끄면 이전과 같은 바이트가 그대로 나간다)
  var photoJpgs = [for (final p in pages) p.jpg];
  if (o.watermark != null && o.formats.any((f) => f == SaveFormat.jpg || f == SaveFormat.png || f == SaveFormat.longImage)) {
    photoJpgs = await _stampPhotos(photoJpgs, o.watermark!);
  }
  final outs = <(String, Uint8List, String)>[]; // 이름, 내용, mime

  for (final f in SaveFormat.values) {
    if (!o.formats.contains(f)) continue;
    switch (f) {
      case SaveFormat.pdf:
        outs.add((
          '${o.name}.pdf',
          o.layout == PageLayout.normal
              ? await _buildPdf(pages, o, maxSide, quality)
              : await _buildLayoutPdf(pages, o, maxSide, quality),
          'application/pdf'
        ));

      case SaveFormat.txt:
        outs.add(('${o.name}.txt', _txtBytes(pages, o), 'text/plain'));

      case SaveFormat.docx:
        outs.add((
          '${o.name}.docx',
          _buildDocx(pages, o),
          'application/vnd.openxmlformats-officedocument.wordprocessingml.document'
        ));

      case SaveFormat.xlsx:
        outs.add((
          '${o.name}.xlsx',
          _buildXlsx(pages),
          'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'
        ));

      case SaveFormat.longImage:
        final long = await compute(stitchLong, (photoJpgs, quality));
        outs.add(('${o.name}_long.jpg', long, 'image/jpeg'));

      case SaveFormat.jpg when o.layout == PageLayout.collage:
        // 콜라주: n장씩 A4 한 장 JPG로
        final chunks = collageChunks(pages.length, o.collageN);
        for (var i = 0; i < chunks.length; i++) {
          final (a, b) = chunks[i];
          final bytes = await compute(collageJpg, (photoJpgs.sublist(a, b), o.collageN, maxSide, quality));
          final suffix = chunks.length == 1 ? '' : '_${(i + 1).toString().padLeft(3, '0')}';
          outs.add(('${o.name}_collage$suffix.jpg', bytes, 'image/jpeg'));
        }

      case SaveFormat.jpg:
      case SaveFormat.png:
        final ext = f.name;
        for (var i = 0; i < pages.length; i++) {
          // 배경을 제거한 페이지는 PNG에서 투명 배경 (JPG·PDF는 흰 배경)
          final cut = pages[i].cutMask;
          final bytes = ext == 'png' && cut != null
              ? await compute(cutoutPng, (photoJpgs[i], cut, pages[i].quarterTurns, maxSide))
              : maxSide == null && ext == 'jpg'
                  ? photoJpgs[i]
                  : await compute(transcode, (photoJpgs[i], ext, maxSide, quality));
          final suffix = pages.length == 1 ? '' : '_${(i + 1).toString().padLeft(3, '0')}';
          outs.add(('${o.name}$suffix.$ext', bytes, ext == 'jpg' ? 'image/jpeg' : 'image/png'));
        }
    }
  }

  if (o.zip && outs.length > 1) {
    final zip = Archive();
    for (final (name, bytes, _) in outs) {
      zip.addFile(ArchiveFile.bytes(name, bytes));
    }
    // 암호가 있으면 AES 암호 ZIP
    final zipPw = o.zipPassword;
    outs
      ..clear()
      ..add((
        '${o.name}.zip',
        Uint8List.fromList(ZipEncoder(password: zipPw == null || zipPw.isEmpty ? null : zipPw).encode(zip)),
        'application/zip'
      ));
  }

  if (target == SaveTarget.share) {
    final dir = await getTemporaryDirectory();
    final xs = <XFile>[];
    for (final (name, bytes, mime) in outs) {
      xs.add(XFile((await File('${dir.path}/$name').writeAsBytes(bytes)).path, mimeType: mime));
    }
    await VaultAuth.external(() => SharePlus.instance.share(ShareParams(files: xs)));
    return null;
  }

  // 기기 저장: 사진은 갤러리로, PDF·TXT는 저장 위치를 고르는 시스템 저장 창으로
  final bothImages = o.formats.contains(SaveFormat.jpg) && o.formats.contains(SaveFormat.png);
  var photos = 0;
  var photoDenied = false;
  final docs = <String>[];
  for (final (name, bytes, mime) in outs) {
    if (mime.startsWith('image/')) {
      if (!photoDenied && photos == 0 && !await Gal.hasAccess(toAlbum: true)) {
        final granted = await VaultAuth.external(() => Gal.requestAccess(toAlbum: true));
        if (!granted) photoDenied = true;
      }
      if (photoDenied) continue; // 권한이 없으면 사진만 건너뛰고 나머지 형식은 계속 저장
      // JPG·PNG를 같이 저장하면 이름이 겹치지 않게 확장자를 이름에 남긴다
      final gname = bothImages ? name.replaceAll('.', '_') : name.substring(0, name.lastIndexOf('.'));
      await Gal.putImageBytes(bytes, album: 'BookScan', name: gname);
      photos++;
    } else {
      final uri = await VaultAuth.external(() => FilePicker.saveFile(fileName: name, bytes: bytes, mimeType: mime));
      if (uri != null) docs.add(name);
    }
  }
  final parts = [
    if (docs.isNotEmpty) docs.join(', '),
    if (photos > 0) '사진 $photos장(갤러리 BookScan 앨범)',
  ];
  if (photoDenied) parts.add('사진은 권한이 없어 저장하지 못했어요');
  if (parts.isEmpty) return '저장하지 않았어요 (저장 창을 닫았어요)';
  return photoDenied ? parts.join(' / ') : '${parts.join(' + ')} 저장 완료';
}

/// 페이지 사진마다 워터마크를 얹는다. 글자는 메인 isolate에서 투명 PNG로 한 번 그리고,
/// 합성은 stampPage(서명 합성과 같은 방식)가 compute 안에서 한다.
Future<List<Uint8List>> _stampPhotos(List<Uint8List> jpgs, String text) async {
  final wm = await renderWatermarkPng(text);
  if (wm == null) return jpgs;
  final out = <Uint8List>[];
  for (final j in jpgs) {
    final d = _jpegSize(j);
    final st = d == null
        ? null
        : watermarkStamp(pageW: d.$1, pageH: d.$2, pngW: wm.width, pngH: wm.height, refFont: wm.refFont);
    if (st == null) {
      out.add(j);
      continue;
    }
    out.add(await compute(stampPage, (j, [(wm.png, st.left, st.top, st.width, st.height, 0)])));
  }
  return out;
}

/// 내보낼 글자 (OCR 글자와 페이지 메모). 조립은 text_export.dart 의 순수 함수가 한다.
List<ExportPage> _exportPages(List<ScanPage> pages) => [for (final p in pages) ExportPage(p.ocr?.text ?? '', p.memo)];

/// TXT 파일 내용. BOM을 붙여야 윈도우 메모장에서도 한글이 깨지지 않는다.
Uint8List _txtBytes(List<ScanPage> pages, SaveOptions o) {
  final ex = _exportPages(pages);
  return buildTxtBytes(ex, docMemo: o.docMemo, includeMemo: o.includeMemo && hasAnyMemo(o.docMemo, ex));
}

/// 파일 크기를 사람이 읽기 쉽게 (KB·MB)
String _fmtSize(int bytes) {
  if (bytes < 1024 * 1024) return '${math.max(1, (bytes / 1024).round())} KB';
  final mb = bytes / (1024 * 1024);
  return '${mb < 10 ? mb.toStringAsFixed(1) : mb.round()} MB';
}

/// 저장 용량 어림. TXT·DOCX·Excel은 인식된 글자로 정확히, 사진 계열은 [probeSizes]로 잰 한 장을 전체 크기에 비례해 늘린다.
class _SizeEstimate {
  const _SizeEstimate(this.probe, this.pages, this.o);

  final Map<String, int>? probe;
  final List<ScanPage> pages;
  final SaveOptions o;

  /// 예상 바이트 (아직 계산 중이면 null)
  int? bytes(SaveFormat f, SaveQuality q) {
    if (pages.isEmpty) return 0;
    if (f == SaveFormat.txt) return _txtBytes(pages, o).length;
    if (f == SaveFormat.docx) return _buildDocx(pages, o).length;
    if (f == SaveFormat.xlsx) return _buildXlsx(pages).length;
    final pr = probe;
    if (pr == null) return null;
    final qi = SaveQuality.values.indexOf(q);
    final maxSide = _qualityInfo[q]!.$2;
    // 줄인 뒤의 픽셀 수 (표준·작게는 큰 페이지도 같은 크기로 줄어든다)
    int outPix(int w, int h) {
      if (maxSide == null) return w * h;
      final s = math.min(1.0, maxSide / math.max(w, h));
      return (w * s).round() * (h * s).round();
    }

    switch (f) {
      case SaveFormat.jpg:
        if (o.layout == PageLayout.collage) {
          // 콜라주 JPG: A4 캔버스 픽셀 x (사진이 차지하는 비율) x (샘플의 픽셀당 바이트), 장수만큼
          final (cw, ch) = collageCanvasPx(maxSide);
          final bpp = pr['jpg$qi']! / math.max(1, outPix(pr['cols']!, pr['rows']!));
          var sum = 0.0;
          for (final (a, b) in collageChunks(pages.length, o.collageN)) {
            final cells = collageLayout([
              for (final p in pages.sublist(a, b)) _jpegSize(p.jpg) ?? (pr['cols']!, pr['rows']!),
            ], o.collageN);
            final fill = cells.fold<double>(0, (s, c) => s + (c == null ? 0 : c.w * c.h)) / (kA4W * kA4H);
            sum += bpp * cw * ch * fill;
          }
          return sum.round();
        }
        return _scaled(pr['jpg$qi']!, outPix, pr).round();
      case SaveFormat.png:
        return _scaled(pr['png$qi']!, outPix, pr).round();
      case SaveFormat.pdf:
        // 사진 + 글자 인식 층·글꼴(부분 내장)은 작다: 약 12KB + 쪽당 1.5KB (실측)
        final extra = o.layout != PageLayout.normal
            ? 4000 + 300 * pages.length // 콜라주·ID 카드 PDF에는 글자 인식 층이 없다
            : o.searchable
                ? 12000 + 1500 * pages.length
                : 4000 + 300 * pages.length;
        return (_scaled(pr['jpg$qi']!, outPix, pr) + extra).round();
      case SaveFormat.longImage:
        // 폭 1200으로 이어 붙이고, 너무 길면 전체 높이 3만 픽셀 안으로 줄인다 (stitchLong과 같다)
        var sumRatio = 0.0;
        for (final p in pages) {
          final d = _jpegSize(p.jpg);
          sumRatio += d == null ? pr['rows']! / pr['cols']! : d.$2 / d.$1;
        }
        final w = math.min(1200.0, 30000 / math.max(sumRatio, 0.01));
        final shrink = math.min(1.0, (w / 1200) * (w / 1200));
        return (_scaled(pr['long$qi']!, (pw, ph) => 1200 * (1200 * ph / pw).round(), pr) * shrink).round();
      case SaveFormat.txt:
      case SaveFormat.docx:
      case SaveFormat.xlsx:
        return null; // 위에서 처리
    }
  }

  /// 샘플 한 장의 결과 크기([outSample])를 모든 페이지로 늘린다:
  /// 페이지마다 (줄인 뒤 픽셀 수 비) × (내용 복잡도 = 원본 JPG 바이트/픽셀 비).
  double _scaled(int outSample, int Function(int w, int h) outPix, Map<String, int> pr) {
    final sw = pr['cols']!, sh = pr['rows']!, slen = pr['orig']!;
    final samplePix = outPix(sw, sh), sampleBpp = slen / (sw * sh);
    var total = 0.0;
    for (final p in pages) {
      final d = _jpegSize(p.jpg);
      if (d == null) {
        total += outSample * p.jpg.length / slen; // 크기를 읽을 수 없으면 바이트 비례로
        continue;
      }
      final (w, h) = d;
      total += outSample * (outPix(w, h) / math.max(1, samplePix)) * ((p.jpg.length / (w * h)) / sampleBpp);
    }
    return total;
  }
}

/// JPEG 헤더에서 (너비, 높이)만 읽는다 (전체를 디코딩하지 않는다). JPEG가 아니면 null.
(int, int)? _jpegSize(Uint8List b) {
  if (b.length < 4 || b[0] != 0xFF || b[1] != 0xD8) return null;
  var i = 2;
  while (i + 9 < b.length) {
    if (b[i] != 0xFF) {
      i++;
      continue;
    }
    final m = b[i + 1];
    if (m == 0xFF) {
      i++;
      continue;
    }
    // SOF 표지: 정밀도 1바이트 뒤에 높이·너비(각 2바이트)
    if (m >= 0xC0 && m <= 0xCF && m != 0xC4 && m != 0xC8 && m != 0xCC) {
      return ((b[i + 7] << 8) | b[i + 8], (b[i + 5] << 8) | b[i + 6]);
    }
    if (m == 0xD8 || (m >= 0xD0 && m <= 0xD7) || m == 0x01) {
      i += 2;
      continue;
    }
    i += 2 + ((b[i + 2] << 8) | b[i + 3]);
  }
  return null;
}

/// OCR 글자(와 메모)를 페이지별로 담은 워드 문서(.docx). 페이지 사이에 쪽 나누기가 들어간다.
Uint8List _buildDocx(List<ScanPage> pages, SaveOptions o) {
  final ex = _exportPages(pages);
  return buildDocxBytes(ex, docMemo: o.docMemo, includeMemo: o.includeMemo && hasAnyMemo(o.docMemo, ex));
}

/// OCR 줄 위치로 만든 표(.xlsx). 페이지마다 시트 하나. 글자 인식이 안 된 페이지는 빈 시트.
Uint8List _buildXlsx(List<ScanPage> pages) => buildXlsxBytes([
      for (final p in pages)
        buildTable([
          for (final l in p.ocr?.lines ?? const <OcrLine>[])
            TableLine(l.text, l.box.left, l.box.top, l.box.right, l.box.bottom)
        ])
    ]);

/// 배치에 맞지 않는 형식을 뺀다: 콜라주는 PDF·JPG만, ID 카드는 PDF만 (비면 PDF).
void _applyLayoutFormats(SaveOptions o) {
  final allowed = switch (o.layout) {
    PageLayout.normal => SaveFormat.values.toSet(),
    PageLayout.collage => {SaveFormat.pdf, SaveFormat.jpg},
    PageLayout.idCard => {SaveFormat.pdf},
  };
  o.formats = o.formats.intersection(allowed);
  if (o.formats.isEmpty) o.formats = {SaveFormat.pdf};
}

/// 콜라주·ID 카드 PDF. 사진 배치는 layout_calc.dart, PDF 조립은 layout_pdf.dart (둘 다 순수 파일).
Future<Uint8List> _buildLayoutPdf(List<ScanPage> pages, SaveOptions o, int? maxSide, int quality) async {
  final jpgs = [
    for (final p in pages) maxSide == null ? p.jpg : await compute(transcode, (p.jpg, 'jpg', maxSide, quality)),
  ];
  void prepare(pw.Document doc) {
    if (o.password != null) doc.document.encryption = PdfPasswordEncryption(doc.document, o.password!);
  }

  final version = o.password != null ? PdfVersion.pdf_1_4 : PdfVersion.pdf_1_5;
  return o.layout == PageLayout.idCard
      ? buildIdCardPdf(jpgs, title: o.name, prepare: prepare, version: version)
      : buildCollagePdf(jpgs, o.collageN, title: o.name, prepare: prepare, version: version);
}

/// 검색 가능한 PDF: 페이지 사진 위에 OCR 글자를 보이지 않게 겹쳐 넣는다.
Future<Uint8List> _buildPdf(List<ScanPage> pages, SaveOptions o, int? maxSide, int quality) async {
  final font = pw.Font.ttf(await rootBundle.load('assets/fonts/NanumGothic-Regular.ttf'));
  // 암호를 걸 때는 객체 스트림이 없는 PDF 1.4로 (호환성)
  final doc = pw.Document(
      title: o.name, creator: '북스캔', version: o.password != null ? PdfVersion.pdf_1_4 : PdfVersion.pdf_1_5);
  if (o.password != null) {
    doc.document.encryption = PdfPasswordEncryption(doc.document, o.password!);
  }
  var pageNo = 0;
  for (final p in pages) {
    final no = ++pageNo; // 페이지는 나중에 그려지므로 번호를 미리 붙잡아 둔다
    final bytes =
        maxSide == null ? p.jpg : await compute(transcode, (p.jpg, 'jpg', maxSide, quality));
    final img = pw.MemoryImage(bytes);
    // OCR 좌표는 원본 픽셀 기준
    final src = pw.MemoryImage(p.jpg);
    final w = PdfPageFormat.a4.width;
    final h = o.a4 ? PdfPageFormat.a4.height : w * src.height! / src.width!;
    // A4면 비율 유지해서 가운데 배치
    final s = o.a4 ? (w / src.width!).clamp(0.0, h / src.height!) : w / src.width!;
    final dx = (w - src.width! * s) / 2, dy = (h - src.height! * s) / 2;

    doc.addPage(pw.Page(
      pageFormat: PdfPageFormat(w, h),
      margin: pw.EdgeInsets.zero,
      build: (_) => pw.Stack(children: [
        pw.Positioned(
            left: dx,
            top: dy,
            child: pw.Image(img, width: src.width! * s, height: src.height! * s, fit: pw.BoxFit.fill)),
        if (o.searchable)
          for (final l in p.ocr?.lines ?? <OcrLine>[])
            if (l.box.width > 0 && l.box.height > 0)
              pw.Positioned(
                left: dx + l.box.left * s,
                top: dy + l.box.top * s,
                child: pw.SizedBox(
                  width: l.box.width * s,
                  height: l.box.height * s,
                  child: pw.FittedBox(
                    fit: pw.BoxFit.fill,
                    child: pw.Text(l.text,
                        style: pw.TextStyle(
                            font: font, fontSize: 10, renderingMode: PdfTextRenderingMode.invisible)),
                  ),
                ),
              ),
        // 워터마크: 가운데 비스듬히 흐린 글자
        if (o.watermark != null)
          pw.Positioned.fill(
            child: pw.Center(
              child: pw.Transform.rotate(
                angle: 0.6,
                child: pw.Opacity(
                  opacity: 0.18,
                  child: pw.Text(o.watermark!,
                      style: pw.TextStyle(font: font, fontSize: w * 0.12, color: PdfColors.grey800)),
                ),
              ),
            ),
          ),
        // 페이지 번호: 아래 가운데
        if (o.pageNumbers)
          pw.Positioned(
            left: 0,
            right: 0,
            bottom: 12,
            child: pw.Center(
              child: pw.Container(
                padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: pw.BoxDecoration(
                    color: PdfColors.white, borderRadius: pw.BorderRadius.circular(6)),
                child: pw.Text('$no / ${pages.length}',
                    style: pw.TextStyle(font: font, fontSize: 10, color: PdfColors.grey700)),
              ),
            ),
          ),
      ]),
    ));
  }
  return doc.save();
}

/// 공유하기: 형식을 (여러 개) 고르고 누르면 안드로이드 공유 창(카카오톡·메일 등)이 열린다.
Future<void> shareDocument(BuildContext context, List<ScanPage> pages, String docName,
    {OcrLang ocrLang = OcrLang.korean}) async {
  final picked = <SaveFormat>{SaveFormat.pdf};
  final formats = await showModalBottomSheet<Set<SaveFormat>>(
    context: context,
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
    builder: (s) => StatefulBuilder(
      builder: (s, set) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('공유하기', style: Theme.of(s).textTheme.titleLarge),
            const SizedBox(height: 4),
            Text('${pages.length}페이지 · 여러 형식을 함께 보낼 수 있어요',
                style: const TextStyle(color: AppColors.muted)),
            const SizedBox(height: 16),
            for (final (f, icon, title, sub) in [
              (SaveFormat.pdf, Icons.picture_as_pdf_rounded, 'PDF 한 개로', '글자 검색 가능'),
              (SaveFormat.jpg, Icons.image_rounded, '사진(JPG)으로', '페이지마다 한 장'),
              (SaveFormat.png, Icons.photo_rounded, '사진(PNG)으로', '무손실, 용량 큼'),
              (SaveFormat.txt, Icons.notes_rounded, '글자(TXT)로', '인식된 글자만'),
              (SaveFormat.docx, Icons.description_rounded, '워드(DOCX)로', '인식된 글자를 편집'),
              (SaveFormat.xlsx, Icons.table_chart_rounded, '엑셀(표)로', '단순한 표만 잘 됩니다'),
              (SaveFormat.longImage, Icons.view_day_rounded, '긴 사진 한 장으로', '페이지를 위아래로 이어붙임'),
            ])
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Material(
                  color: AppColors.card,
                  borderRadius: BorderRadius.circular(16),
                  child: CheckboxListTile(
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    secondary: Icon(icon, color: AppColors.accent),
                    title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text(sub, style: const TextStyle(color: AppColors.muted)),
                    value: picked.contains(f),
                    onChanged: (v) => set(() {
                      v == true ? picked.add(f) : picked.remove(f);
                    }),
                  ),
                ),
              ),
            const SizedBox(height: 4),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                icon: const Icon(Icons.ios_share_rounded),
                label: Text('${picked.length}개 형식 공유'),
                onPressed: picked.isEmpty ? null : () => Navigator.pop(s, picked),
              ),
            ),
          ]),
        ),
      ),
    ),
  );
  if (formats == null || formats.isEmpty) return;
  final o = SaveOptions()
    ..name = safeFileName(docName)
    ..formats = formats
    ..quality = SaveQuality.standard;
  if (!context.mounted) return;
  if (_sharing) return; // 연타로 두 번 만들지 않는다
  _sharing = true;
  final nav = Navigator.of(context, rootNavigator: true);
  final messenger = ScaffoldMessenger.of(context);
  var dialogUp = false;
  void closeDialog() {
    if (dialogUp) {
      dialogUp = false;
      nav.pop();
    }
  }

  try {
    dialogUp = true;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const PopScope(
        canPop: false,
        child: AlertDialog(
          content: Row(children: [
            SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 3)),
            SizedBox(width: 16),
            Expanded(child: Text('공유할 파일을 만드는 중…')),
          ]),
        ),
      ),
    );
    // 글자 인식이 안 끝난 페이지는 TXT·DOCX·엑셀이 비므로 여기서 마저 인식한다
    final needOcr = formats.contains(SaveFormat.txt) ||
        formats.contains(SaveFormat.docx) ||
        formats.contains(SaveFormat.xlsx) ||
        formats.contains(SaveFormat.pdf);
    if (needOcr) {
      for (final p in pages.where((p) => p.ocr == null)) {
        try {
          p.ocr = await Ocr.recognize(p, lang: ocrLang);
        } catch (e) {
          debugPrint('공유 중 OCR 실패: $e');
        }
      }
    }
    await runSave(pages, o, SaveTarget.share);
    closeDialog();
  } catch (e) {
    debugPrint('공유 실패: $e');
    closeDialog();
    messenger.showSnackBar(SnackBar(content: Text(friendlyIoMessage(e, action: '공유'))));
  } finally {
    closeDialog();
    _sharing = false;
  }
}

bool _sharing = false;
