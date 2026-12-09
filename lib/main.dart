import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'backup.dart';
import 'camera_screen.dart';
import 'card_calc.dart';
import 'card_flow.dart';
import 'ocr_lang_screen.dart';
import 'translate_models_screen.dart';
import 'doc_search.dart';
import 'gallery_import.dart' show scanBusy;
import 'document_screen.dart';
import 'ocr.dart';
import 'output_calc.dart' show friendlyIoMessage;
import 'pre_update_guard.dart';
import 'save_sheet.dart';
import 'share_calc.dart';
import 'storage.dart';
import 'theme.dart';
import 'play_build.dart';
import 'updater.dart';
import 'vault_auth.dart';
import 'vault_calc.dart';

void main() => runApp(const BookScanApp());

class BookScanApp extends StatelessWidget {
  const BookScanApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '북스캔',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      home: const LibraryScreen(),
    );
  }
}

/// 첫 화면: 보관된 문서 목록.
class LibraryScreen extends StatefulWidget {
  const LibraryScreen({super.key});

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> with WidgetsBindingObserver {
  /// 보관함의 모든 문서 (잠긴 문서 포함). 화면은 이 목록을 직접 쓰지 않고 [_docs] 만 본다.
  List<ScanDoc>? _all;

  /// 비밀폴더 화면이 열려 있는지
  bool _vaultOpen = false;
  bool _veilUp = false; // 가림막이 떠 있는 동안 true

  /// 지금 화면에 올릴 문서: 보통 화면은 잠기지 않은 문서만, 비밀폴더 화면은 잠긴 문서만.
  /// 목록·폴더 칩·태그·문서 수·검색·선택이 모두 여기서 시작하므로 잠긴 문서는 보통 화면 어디에도 나오지 않는다.
  List<ScanDoc>? get _docs => _all == null ? null : listedDocs(_all!, (d) => d.locked, vaultOpen: _vaultOpen);

  String _query = '';
  bool _searching = false;

  /// 지금 보고 있는 폴더 (null = 전체)
  String? _folder;

  /// 지금 보고 있는 태그 (null = 전체)
  String? _tag;

  /// 검색어에 맞은 문서와 맞은 곳 (문서 id → 맞은 곳). 검색어나 목록이 바뀔 때만 다시 계산한다.
  Map<String, SearchHit> _hits = {};

  List<String> get _allTags => allTags([for (final d in _docs ?? <ScanDoc>[]) d.tags]);

  void _recomputeHits() {
    final terms = searchTerms(_query);
    _hits = terms.isEmpty
        ? {}
        : {
            for (final d in _docs ?? <ScanDoc>[])
              if (searchDoc(d.searchDoc, terms) case final h?) d.id: h,
          };
  }

  /// 폴더·태그 조건에 맞는 문서 (검색어는 따지지 않음)
  bool _inView(ScanDoc d) =>
      (_folder == null || d.folder == _folder) && (_tag == null || hasTag(d.tags, _tag!));

  /// 태그 달기·빼기. 고른 문서들에 한꺼번에 (저장 줄을 거쳐 doc.json 의 태그만 고친다).
  Future<void> _editTags(List<ScanDoc> docs) async {
    if (docs.isEmpty) return;
    final onDocs = allTags([for (final d in docs) d.tags]); // 고른 문서에 붙어 있는 태그
    final add = <String>{}, remove = <String>{};
    final ctl = TextEditingController();
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (s) => StatefulBuilder(
        builder: (s, set) => Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.of(s).viewInsets.bottom),
          child: SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(docs.length == 1 ? '태그' : '태그 (문서 ${docs.length}개)',
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                if (onDocs.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  const Text('붙어 있는 태그 (눌러서 빼기)', style: TextStyle(color: AppColors.muted)),
                  const SizedBox(height: 6),
                  Wrap(spacing: 8, runSpacing: 4, children: [
                    for (final t in onDocs)
                      FilterChip(
                        label: Text('#$t'),
                        selected: !remove.contains(t),
                        showCheckmark: false,
                        onSelected: (_) => set(() => remove.contains(t) ? remove.remove(t) : remove.add(t)),
                      ),
                  ]),
                ],
                const SizedBox(height: 12),
                const Text('달 태그', style: TextStyle(color: AppColors.muted)),
                const SizedBox(height: 6),
                Wrap(spacing: 8, runSpacing: 4, children: [
                  for (final t in _allTags.where((t) => !onDocs.any((o) => o.toLowerCase() == t.toLowerCase())))
                    FilterChip(
                      label: Text('#$t'),
                      selected: add.contains(t),
                      onSelected: (_) => set(() => add.contains(t) ? add.remove(t) : add.add(t)),
                    ),
                ]),
                const SizedBox(height: 8),
                TextField(
                  controller: ctl,
                  decoration: const InputDecoration(
                      labelText: '새 태그 (쉼표로 여러 개)', prefixIcon: Icon(Icons.sell_outlined)),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(onPressed: () => Navigator.pop(s, true), child: const Text('적용')),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
    final typed = parseTagInput(ctl.text);
    ctl.dispose();
    if (ok != true || !mounted) return;
    final addAll = [...add, ...typed];
    if (addAll.isEmpty && remove.isEmpty) return;
    for (final d in docs) {
      await Store.changeTags(d, add: addAll, remove: remove.toList());
    }
    _exitSelect();
    await _refresh();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('문서 ${docs.length}개의 태그를 바꿨습니다')));
    }
  }

  /// 글자 인식이 안 된 페이지를 지금 읽는다 (문서를 하나씩 열어 읽고 저장).
  Future<void> _recognizeMissing(List<ScanDoc> targets) async {
    final todo = targets.where((d) => d.ocrMissing > 0).toList();
    final total = todo.fold<int>(0, (s, d) => s + d.ocrMissing);
    if (total == 0) return;
    final done = ValueNotifier<int>(0);
    var failed = 0;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (d) => PopScope(
        canPop: false,
        child: AlertDialog(
          title: const Text('글자 인식 중'),
          content: ValueListenableBuilder<int>(
            valueListenable: done,
            builder: (_, n, _) => Column(mainAxisSize: MainAxisSize.min, children: [
              LinearProgressIndicator(value: n / total),
              const SizedBox(height: 12),
              Text('$n / $total페이지'),
            ]),
          ),
        ),
      ),
    );
    for (final d in todo) {
      try {
        await Store.load(d);
        for (final p in d.pages.where((p) => p.ocr == null)) {
          try {
            p.ocr = await Ocr.recognize(p, lang: d.ocrLang);
          } catch (_) {
            failed++;
          }
          done.value++;
        }
        await Store.save(d);
      } catch (_) {
        failed++;
      }
      d.pages = [];
    }
    if (mounted) Navigator.of(context, rootNavigator: true).pop();
    done.dispose();
    await _refresh();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(failed == 0 ? '글자 인식을 마쳤습니다' : '글자 인식을 마쳤습니다 (읽지 못한 페이지 $failed장)')));
    }
  }

  List<String> get _folders =>
      listedFolders(_all ?? <ScanDoc>[], (d) => d.locked, (d) => d.folder, vaultOpen: _vaultOpen);

  /// 폴더 고르기 (기존 폴더 / 폴더에서 빼기 / 새 폴더). 취소면 (false, null)
  Future<(bool, String?)> _pickFolder() async {
    final ctl = TextEditingController();
    final r = await showModalBottomSheet<(bool, String?)>(
      context: context,
      isScrollControlled: true,
      builder: (s) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(s).viewInsets.bottom),
        child: SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const ListTile(title: Text('폴더로 이동', style: TextStyle(fontWeight: FontWeight.w700))),
            for (final f in _folders)
              ListTile(
                  leading: const Icon(Icons.folder_rounded, color: AppColors.accent),
                  title: Text(f),
                  onTap: () => Navigator.pop(s, (true, f))),
            ListTile(
                leading: const Icon(Icons.folder_off_outlined),
                title: const Text('폴더에서 빼기'),
                onTap: () => Navigator.pop(s, (true, null))),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
              child: TextField(
                controller: ctl,
                decoration: InputDecoration(
                  labelText: '새 폴더 이름',
                  prefixIcon: const Icon(Icons.create_new_folder_outlined),
                  suffixIcon: IconButton(
                    icon: const Icon(Icons.check_rounded),
                    onPressed: () {
                      if (ctl.text.trim().isNotEmpty) Navigator.pop(s, (true, ctl.text.trim()));
                    },
                  ),
                ),
                onSubmitted: (v) {
                  if (v.trim().isNotEmpty) Navigator.pop(s, (true, v.trim()));
                },
              ),
            ),
          ]),
        ),
      ),
    );
    return r ?? (false, null);
  }

  Future<void> _moveToFolder(List<ScanDoc> docs) async {
    final (ok, folder) = await _pickFolder();
    if (!ok) return;
    for (final d in docs) {
      await Store.setFolder(d, folder);
    }
    _exitSelect();
    _refresh();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(folder == null ? '폴더에서 뺐습니다' : '\'$folder\' 폴더로 옮겼습니다')));
    }
  }

  bool _shrinking = false;

  /// 저장 공간 보기 + 원본 사진 줄이기
  Future<void> _storage() async {
    String mb(int b) => '${(b / 1024 / 1024).toStringAsFixed(1)}MB';
    final total = await Store.totalSize();
    if (!mounted) return;
    final go = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        icon: const Icon(Icons.sd_storage_rounded, color: AppColors.accent, size: 36),
        title: Text('저장 공간 ${mb(total)}'),
        content: Text(
          '문서 ${_docs?.length ?? 0}개 · 페이지 ${_docs?.fold<int>(0, (s, e) => s + e.pageCount) ?? 0}장\n\n'
          '원본 사진을 줄이면 공간을 크게 아낄 수 있어요. 스캔 결과는 그대로이고, '
          '나중에 윤곽을 다시 고칠 때 화질만 조금 낮아질 수 있습니다.',
          style: const TextStyle(height: 1.5),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('닫기')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('원본 사진 줄이기')),
        ],
      ),
    );
    if (go != true || !mounted) return;
    if (_shrinking) return; // 연타로 같은 파일을 동시에 줄이지 않는다
    _shrinking = true;
    final messenger = ScaffoldMessenger.of(context);
    var saved = 0;
    String? fail;
    try {
      final list = List.of(_all ?? <ScanDoc>[]);
      for (var i = 0; i < list.length; i++) {
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(
              duration: const Duration(minutes: 1), content: Text('원본 사진을 줄이는 중… (${i + 1}/${list.length})')));
        saved += await Store.shrinkOriginals(list[i]);
      }
    } catch (e) {
      debugPrint('원본 줄이기 실패: $e');
      fail = friendlyIoMessage(e, action: '원본 줄이기를 완료');
    } finally {
      _shrinking = false;
    }
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(fail ?? '${mb(saved)}를 아꼈습니다')));
    if (mounted) _refresh();
  }

  /// 선택 모드 (여러 문서 골라서 삭제)
  bool _selectMode = false;
  final Set<String> _selected = {};

  void _toggle(ScanDoc d) => setState(() {
        if (!_selected.remove(d.id)) _selected.add(d.id);
      });

  void _exitSelect() => setState(() {
        _selectMode = false;
        _selected.clear();
      });

  Future<void> _deleteSelected() async {
    final targets = _docs!.where((d) => _selected.contains(d.id)).toList();
    if (targets.isEmpty) return;
    final pages = targets.fold<int>(0, (s, d) => s + d.pageCount);
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('문서 ${targets.length}개를 삭제할까요?'),
        content: Text('모두 $pages페이지입니다. 삭제하면 되돌릴 수 없습니다.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('취소')),
          FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
              onPressed: () => Navigator.pop(d, true),
              child: const Text('삭제')),
        ],
      ),
    );
    if (ok != true) return;
    for (final d in targets) {
      await Store.delete(d);
    }
    _exitSelect();
    _refresh();
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('문서 ${targets.length}개를 삭제했습니다')));
    }
  }

  // ── 비밀폴더 ──

  /// 보던 폴더·태그·검색·선택은 화면을 바꿀 때 모두 비운다 (잠긴 문서의 이름이 보통 화면에 남지 않게).
  void _resetView() {
    _folder = null;
    _tag = null;
    _query = '';
    _searching = false;
    _selectMode = false;
    _selected.clear();
    _recomputeHits();
  }

  /// 본인 확인(지문·화면 잠금)을 거쳐 비밀폴더 화면을 연다.
  Future<void> _openVault() async {
    final (ok, msg) = await VaultAuth.authenticate();
    if (!mounted) return;
    if (!ok) {
      if (msg != null) _vaultAlert(msg);
      return;
    }
    // 화면 캡처·최근 앱 미리보기를 먼저 막고, 막지 못하면 열지 않는다
    if (!await VaultAuth.setSecure(true)) {
      if (mounted) _vaultAlert('화면 보호를 켜지 못해 비밀폴더를 열 수 없습니다.');
      return;
    }
    if (!mounted) return;
    setState(() {
      _resetView();
      _vaultOpen = true;
    });
  }

  /// 비밀폴더를 닫는다. [keepFlag] 가 true 면 화면 캡처 막기는 앱이 돌아올 때까지 그대로 둔다(배경으로 갈 때).
  void _closeVault({bool keepFlag = false}) {
    if (!_vaultOpen) return;
    // 비밀폴더 문서를 연 화면이 위에 쌓여 있으면 모두 닫는다 (닫히는 문서는 _open 이 저장한다)
    Navigator.of(context).popUntil((r) => r.isFirst);
    setState(() {
      _vaultOpen = false;
      _resetView();
    });
    if (!keepFlag) VaultAuth.setSecure(false);
  }

  void _vaultAlert(String msg) => showDialog<void>(
        context: context,
        builder: (d) => AlertDialog(
          icon: const Icon(Icons.lock_outline_rounded, size: 32),
          title: const Text('비밀폴더'),
          content: Text(msg, style: const TextStyle(height: 1.5)),
          actions: [FilledButton(onPressed: () => Navigator.pop(d), child: const Text('확인'))],
        ),
      );

  /// 배경으로 가면 다시 잠근다. 사진 고르기·저장 창처럼 일부러 앱 밖을 띄운 동안은 제외(VaultAuth.external).
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused && _vaultOpen && !VaultAuth.busy && !VaultAuth.inExternal) {
      if (_veilUp) return;
      if (Navigator.of(context).canPop()) {
        // 카메라·편집·문서 화면이 올라와 있으면 닫지 않고 가림막만 씌운다 (찍은 사진·편집 내용을 잃지 않는다)
        _veilUp = true;
        Navigator.of(context)
            .push<void>(PageRouteBuilder<void>(
                opaque: true, pageBuilder: (_, _, _) => const _VaultVeil(), transitionDuration: Duration.zero))
            .whenComplete(() => _veilUp = false);
      } else {
        _closeVault(keepFlag: true);
      }
    } else if (state == AppLifecycleState.resumed && !_vaultOpen) {
      VaultAuth.setSecure(false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _shareChannel.setMethodCallHandler(null);
    if (_vaultOpen) VaultAuth.setSecure(false);
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _shareChannel.setMethodCallHandler(_onShared);
    // 첫 실행이면 저장 전에 문서 사본부터 만든다 (끝난 뒤에 목록을 읽는다)
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        await PreUpdateGuard.run(context);
      } catch (e) {
        debugPrint('첫 실행 보호 복사 실패: $e');
      }
      if (!mounted) return;
      try {
        await _refresh();
      } catch (e) {
        debugPrint('목록 읽기 실패: $e');
      }
      if (!mounted) return;
      // 다른 앱의 공유하기로 켜졌으면 받은 사진으로 새 문서를 연다 (업데이트 확인보다 먼저)
      _shareReady = true;
      try {
        _openShared(cleanSharedPaths(await _shareChannel.invokeMethod<List<Object?>>('getInitial')));
      } catch (e) {
        debugPrint('공유 받기 실패: $e');
      }
      if (!mounted) return;
      // 새 버전이 GitHub에 올라와 있으면 알려 준다
      if (selfUpdateEnabled()) Updater.checkAndPrompt(context);
    });
  }

  static const _shareChannel = MethodChannel('bookscan/share');
  bool _shareReady = false;

  /// 공유로 받은 사진으로 새 문서를 연다. 지금 편집 중이던 화면은 그대로 두고 그 위에 새 화면을 쌓는다
  /// (돌아가면 하던 편집이 그대로 있다). 공유 문서는 비밀폴더가 열려 있어도 일반 문서로 만든다.
  Future<void> _onShared(MethodCall call) async {
    if (call.method != 'shared' || !_shareReady) return; // 준비 전 것은 getInitial 이 받는다
    _openShared(cleanSharedPaths(call.arguments));
  }

  void _openShared(List<String> paths) {
    if (paths.isEmpty || !mounted) return;
    // 앞의 공유 사진을 아직 인식 중이면(진행 창이 떠 있음) 끝날 때까지 기다린다
    if (scanBusy) {
      Future.delayed(const Duration(milliseconds: 500), () => _openShared(paths));
      return;
    }
    scanBusy = true; // 새 문서 화면이 올라와 scanPaths 가 시작되면 그쪽이 이어받아 끝에 내린다
    // 그 전에 화면이 닫혀도(뒤로가기·잠금) 영영 걸려 있지 않게, 열기가 끝나면 반드시 내린다
    _open(
        Store.newDoc()
          ..folder = _vaultOpen ? null : _folder
          ..locked = false,
        scanFirst: true,
        gallery: true,
        sharedPaths: paths).whenComplete(() => scanBusy = false);
  }

  Future<void> _refresh() async {
    final docs = await Store.list();
    if (mounted) {
      setState(() {
        _all = docs;
        final shown = _docs!;
        // 보고 있던 폴더가 비어서 없어졌으면 '전체'로
        if (_folder != null && !shown.any((d) => d.folder == _folder)) _folder = null;
        // 태그도 마찬가지
        if (_tag != null && !shown.any((d) => hasTag(d.tags, _tag!))) _tag = null;
        _recomputeHits();
      });
    }
  }

  Future<void> _open(ScanDoc doc, {bool scanFirst = false, bool gallery = false, List<String>? sharedPaths}) async {
    if (!scanFirst) await Store.load(doc);
    if (!mounted) return;
    await Navigator.push(
        context, MaterialPageRoute(
            builder: (_) => DocumentScreen(
                doc: doc, scanFirst: scanFirst, galleryFirst: gallery, knownTags: _allTags, sharedPaths: sharedPaths)));
    final count = doc.pages.length;
    // 저장이 끝난 뒤에 메모리에서 내린다. 페이지가 하나도 없는 문서는 보관함에서도 지운다.
    if (count > 0) {
      await Store.save(doc);
    } else {
      await Store.delete(doc);
    }
    doc.pages = [];
    _refresh();
  }

  /// 명함 촬영: 한 장 찍기 → '명함' 태그 문서로 보관 → 바로 연락처 저장 화면.
  Future<void> _scanCard() async {
    final pages = await Navigator.push<List<ScanPage>>(
        context, MaterialPageRoute(builder: (_) => const CameraScreen(cardMode: true)));
    if (!mounted || pages == null || pages.isEmpty) return;
    final now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final doc = Store.newDoc()
      ..name = '명함 ${now.year}.${two(now.month)}.${two(now.day)} ${two(now.hour)}:${two(now.minute)}'
      ..folder = _vaultOpen ? null : _folder
      ..locked = _vaultOpen
      ..tags = ['명함']
      ..pages = [pages.first];
    try {
      await Store.save(doc);
      await _refresh();
      if (!mounted) return;
      final p = pages.first;
      final img = await decodeImageFromList(p.jpg);
      final cardLike = looksLikeCard(img.width.toDouble(), img.height.toDouble());
      img.dispose();
      if (!cardLike && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('명함 모양과 조금 달라 보입니다. 윤곽이 틀렸으면 문서를 열어 편집에서 고쳐 주세요')));
      }
      if (!mounted) return;
      final r = await cardFromPages(context, doc.pages, lang: doc.ocrLang, askAll: false);
      if (r.ocrChanged) await Store.save(doc); // 읽은 글자를 남겨 검색에 쓰이게
    } catch (e) {
      debugPrint('명함 촬영 저장 실패: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(friendlyIoMessage(e, action: '명함 저장'))));
      }
    } finally {
      doc.pages = [];
      _refresh();
    }
  }

  /// 보관함의 기존 문서를 명함으로 연락처에 저장. 저장하면 '명함' 태그를 단다.
  Future<void> _docToCard(ScanDoc doc) async {
    try {
      await Store.load(doc);
      if (!mounted) return;
      final r = await cardFromPages(context, doc.pages, lang: doc.ocrLang);
      if (r.ocrChanged) await Store.save(doc);
      if (r.saved && !hasTag(doc.tags, '명함')) await Store.changeTags(doc, add: ['명함']);
    } catch (e) {
      debugPrint('명함 저장 실패: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(friendlyIoMessage(e, action: '명함 저장'))));
      }
    } finally {
      doc.pages = [];
      _refresh();
    }
  }

  Future<void> _menu(ScanDoc doc) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (s) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            title: Text(doc.name, style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text('${doc.pageCount}페이지 · ${_date(doc.updated)}',
                style: const TextStyle(color: AppColors.muted)),
          ),
          const Divider(height: 1),
          ListTile(
              leading: const Icon(Icons.share_rounded),
              title: const Text('공유하기'),
              subtitle: const Text('카카오톡·메일 등', style: TextStyle(color: AppColors.muted)),
              onTap: () => Navigator.pop(s, 'share')),
          ListTile(
              leading: const Icon(Icons.contact_page_outlined),
              title: const Text('명함으로 연락처에 저장'),
              subtitle: const Text('이름·전화·메일을 읽어 내 폰 연락처로', style: TextStyle(color: AppColors.muted)),
              onTap: () => Navigator.pop(s, 'card')),
          ListTile(
              leading: const Icon(Icons.drive_file_move_outline),
              title: Text(doc.folder == null ? '폴더로 이동' : '폴더 바꾸기 (지금: ${doc.folder})'),
              onTap: () => Navigator.pop(s, 'folder')),
          ListTile(
              leading: const Icon(Icons.sell_outlined),
              title: Text(doc.tags.isEmpty ? '태그 달기' : '태그 바꾸기 (${doc.tags.map((t) => '#$t').join(' ')})'),
              onTap: () => Navigator.pop(s, 'tags')),
          ListTile(
              leading: Icon(doc.locked ? Icons.lock_open_rounded : Icons.lock_outline_rounded),
              title: Text(doc.locked ? '비밀폴더에서 꺼내기' : '비밀폴더로 옮기기'),
              subtitle: Text(doc.locked ? '다시 보통 목록에 보입니다' : '목록·검색에서 숨기고, 열 때 본인 확인을 합니다',
                  style: const TextStyle(color: AppColors.muted)),
              onTap: () => Navigator.pop(s, 'vault')),
          ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('이름 바꾸기'),
              onTap: () => Navigator.pop(s, 'rename')),
          ListTile(
              leading: const Icon(Icons.delete_outline_rounded, color: Colors.redAccent),
              title: const Text('삭제', style: TextStyle(color: Colors.redAccent)),
              onTap: () => Navigator.pop(s, 'delete')),
        ]),
      ),
    );
    if (!mounted) return;
    if (action == 'share') {
      try {
        await Store.load(doc);
        if (mounted) await shareDocument(context, doc.pages, doc.name, ocrLang: doc.ocrLang);
      } catch (e) {
        debugPrint('목록 공유 실패: $e');
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(friendlyIoMessage(e, action: '공유'))));
        }
      } finally {
        doc.pages = [];
      }
      return;
    }
    if (action == 'card') {
      await _docToCard(doc);
      return;
    }
    if (action == 'vault') {
      final toVault = !doc.locked;
      await Store.setLocked(doc, toVault);
      await _refresh();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(toVault ? '비밀폴더로 옮겼습니다. 보통 목록에서는 보이지 않습니다' : '비밀폴더에서 꺼냈습니다')));
      }
      return;
    }
    if (action == 'folder') {
      await _moveToFolder([doc]);
      return;
    }
    if (action == 'tags') {
      await _editTags([doc]);
      return;
    }
    if (action == 'rename') {
      final ctl = TextEditingController(text: doc.name);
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
      if (name != null && name.isNotEmpty) {
        await Store.rename(doc, name);
        doc.pages = [];
        _refresh();
      }
    } else if (action == 'delete') {
      final ok = await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
          title: const Text('문서를 삭제할까요?'),
          content: Text('\'${doc.name}\' (${doc.pageCount}페이지)\n삭제하면 되돌릴 수 없습니다.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('취소')),
            FilledButton(
                style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
                onPressed: () => Navigator.pop(d, true),
                child: const Text('삭제')),
          ],
        ),
      );
      if (ok == true) {
        await Store.delete(doc);
        _refresh();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final searchingNow = searchTerms(_query).isNotEmpty;
    final docs = _docs?.where((d) => (!searchingNow || _hits.containsKey(d.id)) && _inView(d)).toList();
    final folders = _folders;
    final tags = _allTags;
    // 검색 중, 이 폴더·태그 안에서 글자 인식이 안 된 페이지 (이 문서들은 본문 검색에서 빠져 있다)
    final unread = searchingNow
        ? (_docs ?? <ScanDoc>[]).where((d) => _inView(d) && d.ocrMissing > 0).toList()
        : <ScanDoc>[];
    final unreadPages = unread.fold<int>(0, (s, d) => s + d.ocrMissing);
    return PopScope(
      canPop: !_vaultOpen,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _vaultOpen) _closeVault();
      },
      child: Scaffold(
      appBar: _selectMode
          ? AppBar(
              leading: IconButton(icon: const Icon(Icons.close), onPressed: _exitSelect),
              title: Text('${_selected.length}개 선택'),
              actions: [
                TextButton.icon(
                  icon: Icon(_selected.length == (docs?.length ?? 0)
                      ? Icons.deselect_rounded
                      : Icons.select_all_rounded),
                  label: Text(_selected.length == (docs?.length ?? 0) ? '선택 해제' : '전체 선택'),
                  onPressed: () => setState(() {
                    if (_selected.length == (docs?.length ?? 0)) {
                      _selected.clear();
                    } else {
                      _selected.addAll(docs!.map((d) => d.id));
                    }
                  }),
                ),
              ],
            )
          : AppBar(
        leading: _vaultOpen
            ? IconButton(tooltip: '잠그고 나가기', icon: const Icon(Icons.lock_rounded), onPressed: _closeVault)
            : null,
        title: _searching
            ? TextField(
                autofocus: true,
                decoration: const InputDecoration(
                    hintText: '이름·본문·메모·태그 검색', filled: false, border: InputBorder.none),
                onChanged: (v) => setState(() {
                  _query = v;
                  _recomputeHits();
                }),
              )
            : _vaultOpen
                ? const Text('비밀폴더')
                : Row(children: [
                    const AppLogo(size: 30),
                    const SizedBox(width: 10),
                    const Text('북스캔'),
                  ]),
        actions: [
          if (_docs?.isNotEmpty ?? false)
            IconButton(
              icon: Icon(_searching ? Icons.close : Icons.search_rounded),
              onPressed: () => setState(() {
                _searching = !_searching;
                _query = '';
                _recomputeHits();
              }),
            ),
          if (_docs?.isNotEmpty ?? false)
            IconButton(
              tooltip: '선택',
              icon: const Icon(Icons.checklist_rounded),
              onPressed: () => setState(() => _selectMode = true),
            ),
          PopupMenuButton<String>(
            onSelected: (v) => switch (v) {
              'storage' => _storage(),
              'vault' => _openVault(),
              'lockvault' => _closeVault(),
              'backup' => Backup.create(context, _all ?? [], vaultUnlocked: _vaultOpen),
              'restore' => Backup.restore(context, _refresh),
              'ocrlang' => Navigator.push(context, MaterialPageRoute(builder: (_) => const OcrLangScreen())),
              'translang' => Navigator.push(context, MaterialPageRoute(builder: (_) => const TranslateModelsScreen())),
              'share' => Updater.shareApp(),
              _ => Updater.showAbout(context, onDocsChanged: _refresh),
            },
            itemBuilder: (_) => _vaultOpen
                ? const [
                    PopupMenuItem(
                        value: 'lockvault',
                        child: ListTile(leading: Icon(Icons.lock_rounded), title: Text('잠그고 나가기'))),
                  ]
                : [
              const PopupMenuItem(
                  value: 'vault',
                  child: ListTile(leading: Icon(Icons.lock_outline_rounded), title: Text('비밀폴더'))),
              const PopupMenuItem(
                  value: 'storage',
                  child: ListTile(leading: Icon(Icons.sd_storage_rounded), title: Text('저장 공간'))),
              const PopupMenuItem(
                  value: 'backup',
                  child: ListTile(leading: Icon(Icons.inventory_2_outlined), title: Text('백업 파일 만들기'))),
              const PopupMenuItem(
                  value: 'restore',
                  child: ListTile(leading: Icon(Icons.settings_backup_restore_rounded), title: Text('백업 가져오기'))),
              const PopupMenuItem(
                  value: 'ocrlang',
                  child: ListTile(leading: Icon(Icons.translate_rounded), title: Text('OCR 언어 추가'))),
              const PopupMenuItem(
                  value: 'translang',
                  child: ListTile(leading: Icon(Icons.g_translate_rounded), title: Text('번역 언어'))),
              if (githubShareEnabled())
                const PopupMenuItem(
                    value: 'share',
                    child: ListTile(leading: Icon(Icons.ios_share_rounded), title: Text('앱 공유하기'))),
              PopupMenuItem(
                  value: 'about',
                  child: ListTile(
                      leading: Icon(Icons.info_outline_rounded),
                      title: Text(selfUpdateEnabled() ? '앱 정보·업데이트' : '앱 정보'))),
            ],
          ),
        ],
      ),
      body: docs == null
          ? const Center(child: CircularProgressIndicator())
          : _docs!.isEmpty
              ? (_vaultOpen ? const _VaultEmpty() : const _Empty())
              : Column(children: [
                  if (unreadPages > 0)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                      child: Row(children: [
                        Expanded(
                          child: Text('글자 인식 안 된 페이지 $unreadPages장 (문서 ${unread.length}개)는 본문 검색에서 빠져 있어요',
                              style: const TextStyle(color: AppColors.muted, fontSize: 12.5)),
                        ),
                        TextButton(onPressed: () => _recognizeMissing(unread), child: const Text('지금 인식')),
                      ]),
                    ),
                  if (folders.isNotEmpty)
                    SizedBox(
                      height: 48,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        children: [
                          for (final f in <String?>[null, ...folders])
                            Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: ChoiceChip(
                                avatar: Icon(f == null ? Icons.all_inbox_rounded : Icons.folder_rounded,
                                    size: 18),
                                label: Text(f ?? '전체'),
                                selected: _folder == f,
                                onSelected: (_) => setState(() => _folder = f),
                              ),
                            ),
                        ],
                      ),
                    ),
                  if (tags.isNotEmpty)
                    SizedBox(
                      height: 44,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        children: [
                          for (final t in <String?>[null, ...tags])
                            Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: FilterChip(
                                visualDensity: VisualDensity.compact,
                                showCheckmark: false,
                                label: Text(t == null ? '태그 전체' : '#$t'),
                                selected: _tag == t,
                                onSelected: (_) => setState(() => _tag = t),
                              ),
                            ),
                        ],
                      ),
                    ),
                  Expanded(
                    child: RefreshIndicator(
                  onRefresh: _refresh,
                  child: GridView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 120),
                    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 2, childAspectRatio: 0.66, mainAxisSpacing: 16, crossAxisSpacing: 16),
                    itemCount: docs.length,
                    itemBuilder: (_, i) => _DocCard(
                      doc: docs[i],
                      hit: _hits[docs[i].id],
                      selectMode: _selectMode,
                      selected: _selected.contains(docs[i].id),
                      onTap: () => _selectMode ? _toggle(docs[i]) : _open(docs[i]),
                      // 길게 누르면 선택 모드로
                      onLongPress: () {
                        HapticFeedback.selectionClick();
                        setState(() => _selectMode = true);
                        _toggle(docs[i]);
                      },
                      onMenu: () => _menu(docs[i]),
                    ),
                  ),
                ),
                  ),
                ]),
      bottomNavigationBar: !_selectMode
          ? null
          : SafeArea(
              child: Container(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                decoration: const BoxDecoration(
                    color: AppColors.surface, border: Border(top: BorderSide(color: Colors.white10))),
                child: Row(children: [
                  Expanded(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 4)),
                      onPressed: _selected.isEmpty
                          ? null
                          : () => _moveToFolder(_docs!.where((d) => _selected.contains(d.id)).toList()),
                      child: const Text('폴더로'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 4)),
                      onPressed: _selected.isEmpty
                          ? null
                          : () => _editTags(_docs!.where((d) => _selected.contains(d.id)).toList()),
                      child: const Text('태그'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  // 비밀폴더 안에서는 백업 창(저장 위치 고르기)을 띄우면 앱이 배경으로 가 잠기므로 보통 화면의 '백업 파일 만들기'로 한다
                  if (!_vaultOpen) ...[
                    Expanded(
                      child: OutlinedButton(
                        style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 4)),
                        onPressed: _selected.isEmpty
                            ? null
                            : () => Backup.create(context, _docs!.where((d) => _selected.contains(d.id)).toList()),
                        child: const Text('백업'),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    flex: 2,
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                          backgroundColor: Colors.redAccent, foregroundColor: Colors.white),
                      onPressed: _selected.isEmpty ? null : _deleteSelected,
                      icon: const Icon(Icons.delete_outline_rounded),
                      label: Text(_selected.isEmpty ? '문서를 고르세요' : '${_selected.length}개 삭제'),
                    ),
                  ),
                ]),
              ),
            ),
      floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
      // 주 행동: 스캔 시작 · 보조: 갤러리 사진으로 시작
      floatingActionButton: _selectMode ? null : Row(mainAxisSize: MainAxisSize.min, children: [
        Material(
          color: AppColors.card,
          shape: const CircleBorder(side: BorderSide(color: Colors.white24)),
          child: IconButton(
            tooltip: '사진에서 가져오기',
            padding: const EdgeInsets.all(14),
            icon: const Icon(Icons.photo_library_rounded),
            onPressed: () => _open(Store.newDoc()
              ..folder = _folder
              ..locked = _vaultOpen, scanFirst: true, gallery: true),
          ),
        ),
        const SizedBox(width: 10),
        // 명함 촬영: 한 장 찍고 바로 연락처 저장 화면으로
        Material(
          color: AppColors.card,
          shape: const StadiumBorder(side: BorderSide(color: Colors.white24)),
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTap: _scanCard,
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.contact_page_rounded, size: 22),
                SizedBox(width: 6),
                Text('명함', style: TextStyle(fontWeight: FontWeight.w600)),
              ]),
            ),
          ),
        ),
        const SizedBox(width: 10),
        GradientButton(
          icon: Icons.document_scanner_rounded,
          label: '스캔 시작',
          onTap: () => _open(Store.newDoc()
            ..folder = _folder
            ..locked = _vaultOpen, scanFirst: true),
        ),
      ]),
    ));
  }
}

String _date(DateTime d) {
  final now = DateTime.now();
  String two(int v) => v.toString().padLeft(2, '0');
  if (d.year == now.year && d.month == now.month && d.day == now.day) {
    return '오늘 ${two(d.hour)}:${two(d.minute)}';
  }
  return '${d.year}.${two(d.month)}.${two(d.day)}';
}

class _DocCard extends StatelessWidget {
  const _DocCard({
    required this.doc,
    required this.onTap,
    required this.onLongPress,
    required this.onMenu,
    this.hit,
    this.selectMode = false,
    this.selected = false,
  });

  final ScanDoc doc;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback onMenu;

  /// 검색 중이면 맞은 곳 (이름에서만 맞았으면 줄은 비어 있다)
  final SearchHit? hit;
  final bool selectMode;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: Stack(clipBehavior: Clip.none, children: [
            // 뒤에 겹친 종이 (여러 페이지 느낌)
            if (doc.pageCount > 1)
              Positioned.fill(
                left: 6,
                right: -6,
                top: -6,
                bottom: 6,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                      color: AppColors.card, borderRadius: BorderRadius.circular(16)),
                ),
              ),
            Positioned.fill(
              child: Container(
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: AppColors.card,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: Colors.white10),
                  boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 14, offset: Offset(0, 6))],
                ),
                child: doc.thumbPath == null
                    ? const Icon(Icons.description_outlined, color: AppColors.muted, size: 40)
                    : Image.file(File(doc.thumbPath!),
                        fit: BoxFit.cover,
                        // 같은 경로라도 수정되면 새로 읽도록
                        key: ValueKey('${doc.thumbPath}${doc.updated}')),
              ),
            ),
            // 선택 표시 / 메뉴 버튼
            if (selectMode)
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    color: selected ? AppColors.accent.withValues(alpha: .18) : Colors.black26,
                    border: Border.all(color: selected ? AppColors.accent : Colors.transparent, width: 3),
                  ),
                ),
              ),
            Positioned(
              right: 4,
              top: 4,
              child: selectMode
                  ? Padding(
                      padding: const EdgeInsets.all(6),
                      child: Icon(selected ? Icons.check_circle_rounded : Icons.radio_button_unchecked,
                          color: selected ? AppColors.accent : Colors.white,
                          size: 26,
                          shadows: const [Shadow(blurRadius: 6)]),
                    )
                  : Material(
                      color: Colors.black45,
                      shape: const CircleBorder(),
                      child: IconButton(
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.more_vert_rounded, size: 20),
                        onPressed: onMenu,
                      ),
                    ),
            ),
            Positioned(
              right: 8,
              bottom: 8,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: .7), borderRadius: BorderRadius.circular(8)),
                child: Text('${doc.pageCount}p',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
              ),
            ),
          ]),
        ),
        const SizedBox(height: 10),
        Text(doc.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
        const SizedBox(height: 2),
        Text([_date(doc.updated), ...doc.tags.map((t) => '#$t')].join(' '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: AppColors.muted, fontSize: 12)),
        if (hit != null && hit!.line.isNotEmpty)
          Text(hit!.line,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: AppColors.accent, fontSize: 12)),
        if (hit != null && doc.ocrMissing > 0)
          Text('글자 인식 안 된 페이지 ${doc.ocrMissing}장',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.orangeAccent, fontSize: 11.5)),
      ]),
    );
  }
}

class _VaultEmpty extends StatelessWidget {
  const _VaultEmpty();

  @override
  Widget build(BuildContext context) => const Center(
        child: Padding(
          padding: EdgeInsets.fromLTRB(40, 0, 40, 120),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.lock_outline_rounded, size: 56, color: AppColors.muted),
            SizedBox(height: 16),
            Text('비밀폴더가 비어 있어요', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            SizedBox(height: 10),
            Text("문서 카드의 ⋮ 메뉴에서 '비밀폴더로 옮기기'를 고르면 여기에 모입니다.\n여기서 스캔을 시작하면 새 문서도 비밀폴더에 저장됩니다.",
                textAlign: TextAlign.center, style: TextStyle(color: AppColors.muted, height: 1.6)),
          ]),
        ),
      );
}

class _Empty extends StatelessWidget {
  const _Empty();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(40, 0, 40, 120),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          // 아이콘에 은은한 빛
          Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(32),
              boxShadow: [BoxShadow(color: AppColors.accent.withValues(alpha: .35), blurRadius: 40)],
            ),
            child: const AppLogo(size: 120),
          ),
          const SizedBox(height: 28),
          const Text('책을 스캐너처럼',
              style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800, letterSpacing: -.5)),
          const SizedBox(height: 10),
          const Text(
            '셔터만 누르세요. 휘어진 페이지는 펴고,\n여러 장은 나누고, 글자까지 읽어 드립니다.\n\n갤러리 사진은 왼쪽 아래 버튼으로 가져오세요.',
            textAlign: TextAlign.center,
            style: TextStyle(color: AppColors.muted, height: 1.6),
          ),
          const SizedBox(height: 40),
          const Text(kCopyright, style: TextStyle(color: Colors.white24, fontSize: 11)),
        ]),
      ),
    );
  }
}

/// 비밀폴더가 열린 채 배경으로 갔다 돌아왔을 때, 카메라·편집·문서 화면을 닫지 않고 위에 씌우는 가림막.
/// 본인 확인을 통과해야 걷힌다(찍은 사진·편집 중인 내용은 그대로 남는다).
class _VaultVeil extends StatefulWidget {
  const _VaultVeil();

  @override
  State<_VaultVeil> createState() => _VaultVeilState();
}

class _VaultVeilState extends State<_VaultVeil> with WidgetsBindingObserver {
  bool _tried = false;
  bool _asking = false;
  String? _msg;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed && !_tried) _unlock();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 돌아오면 한 번만 자동으로 확인 창을 띄운다 (실패하면 버튼으로 다시)
    if (state == AppLifecycleState.resumed && !_tried) _unlock();
  }

  Future<void> _unlock() async {
    if (_asking) return;
    _tried = true;
    _asking = true;
    final (ok, msg) = await VaultAuth.authenticate();
    _asking = false;
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop();
    } else {
      setState(() => _msg = msg);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: false,
        child: Scaffold(
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.lock_outline_rounded, size: 48),
                const SizedBox(height: 16),
                const Text('비밀폴더가 잠겼어요', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                Text(_msg ?? '하던 작업은 그대로 있습니다. 본인 확인을 하면 이어서 할 수 있어요.',
                    textAlign: TextAlign.center, style: const TextStyle(height: 1.5)),
                const SizedBox(height: 20),
                FilledButton(onPressed: _unlock, child: const Text('본인 확인')),
              ]),
            ),
          ),
        ),
      );
}
