import 'package:flutter/material.dart';

import 'camera_screen.dart';
import 'card_flow.dart';
import 'doc_notes_screen.dart';
import 'gallery_import.dart';
import 'editor_screen.dart';
import 'ocr.dart';
import 'output_calc.dart' show friendlyIoMessage;
import 'pages.dart';
import 'save_sheet.dart';
import 'storage.dart';
import 'theme.dart';

/// 문서 하나를 여는 화면: 페이지 목록, 편집, 더 스캔하기, 순서 바꾸기, 저장.
/// 바뀔 때마다 기기에 자동 보관된다.
class DocumentScreen extends StatefulWidget {
  const DocumentScreen(
      {super.key, required this.doc, this.scanFirst = false, this.galleryFirst = false, this.knownTags = const [], this.sharedPaths});

  final ScanDoc doc;

  /// 보관함 전체에서 쓰는 태그 (태그·메모 화면의 추천)
  final List<String> knownTags;

  /// 새 문서면 바로 촬영부터
  final bool scanFirst;

  /// 새 문서를 갤러리 사진으로 시작
  final bool galleryFirst;

  /// 다른 앱의 공유하기로 받은 사진 경로들 (있으면 고르기 대신 이 사진으로 시작)
  final List<String>? sharedPaths;

  @override
  State<DocumentScreen> createState() => _DocumentScreenState();
}

class _DocumentScreenState extends State<DocumentScreen> {
  List<ScanPage> get _pages => widget.doc.pages;

  /// 선택 모드 (선택한 페이지 없이도 켤 수 있게)
  bool _selectMode = false;

  Future<bool> _confirm(String title, String body) async =>
      await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('취소')),
            FilledButton(
                style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
                onPressed: () => Navigator.pop(d, true),
                child: const Text('삭제')),
          ],
        ),
      ) ==
      true;

  /// 문서 전체 삭제 (페이지를 비우고 닫으면 보관함에서 지워진다)
  Future<void> _deleteDoc() async {
    final ok = await _confirm('이 문서를 삭제할까요?', '${widget.doc.name} (${_pages.length}페이지)\n삭제하면 되돌릴 수 없습니다.');
    if (!ok || !mounted) return;
    _pages.clear();
    Navigator.pop(context);
  }
  bool _reorder = false;

  @override
  void initState() {
    super.initState();
    _runOcr();
    if (widget.scanFirst) WidgetsBinding.instance.addPostFrameCallback((_) => _scan(first: true, gallery: widget.galleryFirst));
  }

  void _persist() => Store.save(widget.doc);

  /// 태그·문서 메모·페이지 메모 화면
  Future<void> _notes() async {
    await Navigator.push(
        context, MaterialPageRoute(builder: (_) => DocNotesScreen(doc: widget.doc, knownTags: widget.knownTags)));
    if (!mounted) return;
    setState(() {});
    _persist();
    _runOcr(); // 인식 언어를 바꿔 다시 읽기로 한 페이지
  }

  Future<void> _rename() async {
    final ctl = TextEditingController(text: widget.doc.name);
    final name = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('문서 이름'),
        content: TextField(controller: ctl, autofocus: true),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('취소')),
          FilledButton(onPressed: () => Navigator.pop(d, ctl.text.trim()), child: const Text('확인')),
        ],
      ),
    );
    if (name == null || name.isEmpty) return;
    setState(() => widget.doc.name = name);
    _persist();
  }
  bool _busy = false;
  String? _busyText;

  /// 선택 모드에서 고른 페이지 (비어 있으면 선택 모드 아님)
  final Set<ScanPage> _selected = {};

  /// 글자 인식이 안 된 페이지를 뒤에서 차례로 OCR 한다.
  Future<void> _ocrQueue = Future.value();
  final Set<ScanPage> _queued = {};

  void _runOcr() {
    for (final p in _pages.where((p) => p.ocr == null && !_queued.contains(p))) {
      _queued.add(p);
      _ocrQueue = _ocrQueue.then((_) async {
        final jpg = p.jpg;
        final lang = widget.doc.ocrLang;
        try {
          final r = await Ocr.recognize(p, lang: lang);
          // 그 사이 필터를 바꿨거나 인식 언어를 바꿨으면 버린다
          if (identical(p.jpg, jpg) && lang == widget.doc.ocrLang) p.ocr = r;
        } catch (e) {
          p.ocr = OcrResult([]);
          debugPrint('OCR 실패: $e');
        }
        _queued.remove(p);
        _persist();
        if (mounted) setState(() {});
        if (p.ocr == null) _runOcr();
      });
    }
  }

  /// 연속 촬영(자동 인식) → 편집 화면 → 문서에 추가.
  Future<void> _scan({bool first = false, bool gallery = false}) async {
    final nav = Navigator.of(context);
    // 갤러리에서 가져오기는 카메라 화면을 거치지 않고 바로 편집 화면으로
    final fresh = gallery
        ? (widget.sharedPaths != null ? await scanPaths(context, widget.sharedPaths!) : await pickAndScan(context))
        : await nav.push<List<ScanPage>>(MaterialPageRoute(builder: (_) => const CameraScreen()));
    if (fresh != null && fresh.isNotEmpty && mounted) {
      await nav.push(MaterialPageRoute(builder: (_) => EditorScreen(pages: fresh, ocrLang: widget.doc.ocrLang)));
    }
    if (fresh == null || fresh.isEmpty || !mounted) {
      // 새 문서인데 아무것도 안 찍었으면 닫기
      if (first && _pages.isEmpty && mounted) nav.pop();
      return;
    }
    setState(() => _pages.addAll(fresh));
    _persist();
    _runOcr();
  }

  Future<void> _edit(int i) async {
    await Navigator.push(
        context, MaterialPageRoute(builder: (_) => EditorScreen(pages: _pages, initial: i, ocrLang: widget.doc.ocrLang)));
    setState(() => _selected.removeWhere((p) => !_pages.contains(p)));
    _persist();
    _runOcr();
  }

  void _toggle(int i) => setState(() {
        final p = _pages[i];
        if (!_selected.remove(p)) _selected.add(p);
      });

  Future<void> _save() async {
    if (_busy) return;
    final messenger = ScaffoldMessenger.of(context);
    final res = await showSaveSheet(context, _pages, _selected, widget.doc.name, docMemo: widget.doc.memo);
    if (res == null) return;
    final (o, target) = res;
    if (target == SaveTarget.card) {
      if (!mounted) return;
      // 현재 페이지: 고른 페이지가 있으면 그중 첫 장, 없으면 첫 페이지
      final cur = _selected.isEmpty ? 0 : _pages.indexWhere(_selected.contains);
      final r = await cardFromPages(context, _pages, current: cur < 0 ? 0 : cur, lang: widget.doc.ocrLang);
      if (r.ocrChanged) _persist();
      return;
    }
    final targets = o.onlySelected && _selected.isNotEmpty
        ? _pages.where(_selected.contains).toList()
        : List.of(_pages);

    setState(() => _busy = true);
    try {
      // 글자 검색 PDF나 TXT는 OCR이 끝나야 한다
      final needOcr = o.formats.contains(SaveFormat.txt) ||
          o.formats.contains(SaveFormat.docx) ||
          o.formats.contains(SaveFormat.xlsx) ||
          (o.formats.contains(SaveFormat.pdf) && o.searchable) ||
          (target == SaveTarget.print && o.searchable);
      if (needOcr && targets.any((p) => p.ocr == null)) {
        setState(() => _busyText = '글자 인식 마무리 중…');
        _runOcr();
        await _ocrQueue;
      }
      setState(() => _busyText = target == SaveTarget.print ? '인쇄 준비 중…' : '저장 파일 만드는 중…');
      final msg = await runSave(targets, o, target);
      if (msg != null) {
        messenger.showSnackBar(SnackBar(
            content: Row(children: [
          const Icon(Icons.check_circle, color: AppColors.accent),
          const SizedBox(width: 10),
          Expanded(child: Text(msg)),
        ])));
      }
    } catch (e) {
      debugPrint('저장 실패: $e');
      messenger.showSnackBar(SnackBar(
          content: Text(target == SaveTarget.print
              ? friendlyIoMessage(e, action: '인쇄를 준비')
              : friendlyIoMessage(e, action: '저장'))));
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _busyText = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final pending = _pages.where((p) => p.ocr == null).length;
    final selecting = _selectMode || _selected.isNotEmpty;
    return Scaffold(
      appBar: AppBar(
        leading: selecting
            ? IconButton(
                icon: const Icon(Icons.close),
                onPressed: () => setState(() {
                      _selected.clear();
                      _selectMode = false;
                    }))
            : null,
        title: selecting
            ? Text('${_selected.length}개 선택')
            : _reorder
                ? const Text('순서 바꾸기')
                : GestureDetector(
                    onTap: _rename,
                    child: Row(children: [
                      Flexible(child: Text(widget.doc.name, overflow: TextOverflow.ellipsis)),
                      const SizedBox(width: 6),
                      const Icon(Icons.edit_outlined, size: 18, color: AppColors.muted),
                    ]),
                  ),
        actions: [
          if (_reorder)
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
                onPressed: () {
                  setState(() => _reorder = false);
                  _persist();
                },
                child: const Text('완료'),
              ),
            )
          else ...[
          if (!selecting && _pages.isNotEmpty)
            IconButton(
              tooltip: '공유하기',
              icon: const Icon(Icons.share_rounded),
              onPressed: _busy
                  ? null
                  : () => shareDocument(context, _pages, widget.doc.name, ocrLang: widget.doc.ocrLang),
            ),
          if (!selecting && _pages.isNotEmpty)
            IconButton(
              tooltip: '선택해서 삭제·저장',
              icon: const Icon(Icons.checklist_rounded),
              onPressed: () => setState(() => _selectMode = true),
            ),
          if (!selecting)
            PopupMenuButton<String>(
              onSelected: (v) {
                if (v == 'reorder') setState(() => _reorder = true);
                if (v == 'notes') _notes();
                if (v == 'delete') _deleteDoc();
              },
              itemBuilder: (_) => [
                if (_pages.length > 1)
                  const PopupMenuItem(
                      value: 'reorder',
                      child: ListTile(leading: Icon(Icons.swap_vert_rounded), title: Text('순서 바꾸기'))),
                const PopupMenuItem(
                    value: 'notes',
                    child: ListTile(leading: Icon(Icons.sticky_note_2_outlined), title: Text('태그·메모'))),
                const PopupMenuItem(
                    value: 'delete',
                    child: ListTile(
                        leading: Icon(Icons.delete_outline_rounded, color: Colors.redAccent),
                        title: Text('문서 삭제', style: TextStyle(color: Colors.redAccent)))),
              ],
            ),
          if (selecting) ...[
            TextButton(
              onPressed: () => setState(() {
                if (_selected.length == _pages.length) {
                  _selected.clear();
                } else {
                  _selected.addAll(_pages);
                }
              }),
              child: Text(_selected.length == _pages.length ? '선택 해제' : '전체 선택'),
            ),
            IconButton(
              tooltip: '선택한 페이지 삭제',
              icon: const Icon(Icons.delete_outline_rounded, color: Colors.redAccent),
              onPressed: _selected.isEmpty
                  ? null
                  : () async {
                      final n = _selected.length;
                      final ok = await _confirm('페이지 $n장을 삭제할까요?', '삭제하면 되돌릴 수 없습니다.');
                      if (!ok) return;
                      setState(() {
                        _pages.removeWhere(_selected.contains);
                        _selected.clear();
                        _selectMode = false;
                      });
                      _persist();
                      if (_pages.isEmpty && mounted) Navigator.of(this.context).pop();
                    },
            ),
          ],
          ],
        ],
      ),
      body: Stack(children: [
        _reorder
            ? _ReorderList(pages: _pages, onChanged: () => setState(() {}))
            : _pages.isEmpty
            ? const SizedBox()
            : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
                  child: Text(
                    pending > 0
                        ? '${_pages.length}페이지 · 글자 인식 중 ($pending)'
                        : selecting
                            ? '저장할 페이지를 눌러 고르세요'
                            : '${_pages.length}페이지 · 눌러서 편집 · 길게 눌러 골라 저장',
                    style: const TextStyle(color: AppColors.muted, fontSize: 13),
                  ),
                ),
                if (!selecting && (widget.doc.tags.isNotEmpty || widget.doc.memo.isNotEmpty))
                  InkWell(
                    onTap: _notes,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
                      child: Text(
                        [
                          if (widget.doc.tags.isNotEmpty) widget.doc.tags.map((t) => '#$t').join(' '),
                          if (widget.doc.memo.isNotEmpty) widget.doc.memo.replaceAll(RegExp(r'\s+'), ' '),
                        ].join(' · '),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: AppColors.accent, fontSize: 13),
                      ),
                    ),
                  ),
                Expanded(
                  child: PageGrid(
                    pages: _pages,
                    selected: _selected,
                    selectMode: selecting,
                    onTap: (i) => selecting ? _toggle(i) : _edit(i),
                    onLongPress: _toggle,
                  ),
                ),
              ]),
        if (_busy)
          Positioned.fill(
            child: ColoredBox(
              color: Colors.black54,
              child: Center(
                child: Container(
                  padding: const EdgeInsets.all(24),
                  decoration: BoxDecoration(
                      color: AppColors.surface, borderRadius: BorderRadius.circular(20)),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    const CircularProgressIndicator(),
                    if (_busyText != null) ...[const SizedBox(height: 16), Text(_busyText!)],
                  ]),
                ),
              ),
            ),
          ),
      ]),
      // 다음 행동: 저장(주) · 더 스캔(보조). 선택 중이면 선택한 페이지 저장.
      bottomNavigationBar: _reorder || _pages.isEmpty
          ? null
          : SafeArea(
              child: Container(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                decoration: const BoxDecoration(
                  color: AppColors.surface,
                  border: Border(top: BorderSide(color: Colors.white10)),
                ),
                child: Row(children: [
                  if (!selecting) ...[
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _busy ? null : _scan,
                        icon: const Icon(Icons.add_a_photo_outlined),
                        label: const Text('더 스캔'),
                      ),
                    ),
                    const SizedBox(width: 12),
                  ],
                  Expanded(
                    flex: 2,
                    child: FilledButton.icon(
                      onPressed: _busy ? null : _save,
                      icon: const Icon(Icons.download_rounded),
                      label: Text(selecting ? '선택한 ${_selected.length}장 저장' : '저장 (PDF·JPG)'),
                    ),
                  ),
                ]),
              ),
            ),
    );
  }
}


/// 끌어서 순서를 바꾸는 목록.
class _ReorderList extends StatelessWidget {
  const _ReorderList({required this.pages, required this.onChanged});

  final List<ScanPage> pages;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    return ReorderableListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
      itemCount: pages.length,
      buildDefaultDragHandles: false,
      onReorderItem: (from, to) {
        pages.insert(to, pages.removeAt(from));
        onChanged();
      },
      itemBuilder: (context, i) => ReorderableDelayedDragStartListener(
        key: ObjectKey(pages[i]),
        index: i,
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 5),
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(color: AppColors.card, borderRadius: BorderRadius.circular(14)),
          child: Row(children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.memory(pages[i].jpg, width: 54, height: 72, fit: BoxFit.cover, cacheWidth: 120),
            ),
            const SizedBox(width: 16),
            Text('${i + 1}페이지', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            const Spacer(),
            ReorderableDragStartListener(
              index: i,
              child: const Padding(
                padding: EdgeInsets.all(12),
                child: Icon(Icons.drag_handle_rounded, color: AppColors.muted),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}
