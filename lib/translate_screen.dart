import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'ocr.dart';
import 'theme.dart';
import 'vault_auth.dart';
import 'translate_models_screen.dart';
import 'translate_service.dart';
import 'translate_text.dart';

/// 번역 화면: 원문·대상 언어를 고르고, OCR 글자를 문단으로 묶어 번역한다.
class TranslateScreen extends StatefulWidget {
  const TranslateScreen({super.key, required this.lines, required this.ocrLang});

  final List<TLine> lines;
  final OcrLang ocrLang;

  @override
  State<TranslateScreen> createState() => _TranslateScreenState();
}

class _TranslateScreenState extends State<TranslateScreen> {
  late TLang _src = defaultSourceFor(widget.ocrLang);
  TLang _tgt = kKorean;
  late final List<String> _paras = groupLines(widget.lines);
  List<String>? _result;
  var _showOriginal = false;
  var _busy = false;
  String _status = '';
  Map<String, bool> _have = {};

  @override
  void initState() {
    super.initState();
    _refreshHave();
    TranslateService.loadPrefs().then((p) {
      if (!mounted) return;
      setState(() {
        if (p.source != null) _src = tlangByCode(p.source!, _src);
        _tgt = tlangByCode(p.target, kKorean);
      });
    });
  }

  void _msg(String s) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));

  Future<void> _refreshHave() async {
    final r = await Future.wait([for (final l in kTranslateLangs) TranslateService.isDownloaded(l)]);
    if (!mounted) return;
    setState(() => _have = {for (var i = 0; i < kTranslateLangs.length; i++) kTranslateLangs[i].code: r[i]});
  }

  /// 받기 확인 → 받기. 실패하면 한국어 안내와 '다시 시도'. 모두 받으면 true.
  Future<bool> _downloadWithConfirm(List<TLang> need) async {
    if (need.isEmpty) return true;
    if (!mounted) return false;
    final names = need.map((l) => l.label).join(', ');
    final go = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('번역 모델 받기'),
        content: Text('받을 모델: $names (약 ${need.length * kModelMb}MB)\n\n'
            '약 30MB이고, Wi-Fi가 아니면 모바일 데이터가 쓰입니다. 한 번 받으면 인터넷 없이 번역합니다. '
            '모델은 Google이 제공하며 비용은 없습니다.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('취소')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('받기')),
        ],
      ),
    );
    if (go != true || !mounted) return false;
    final wasBusy = _busy;
    setState(() => _busy = true);
    try {
      for (var i = 0; i < need.length; i++) {
        while (true) {
          setState(() => _status = '번역 모델 받는 중 (${need[i].label}, ${i + 1}/${need.length})');
          final fail = await TranslateService.downloadEx(need[i]);
          if (fail == null) break;
          if (!mounted) return false;
          final retry = await showDialog<bool>(
            context: context,
            builder: (d) => AlertDialog(
              title: Text('${need[i].label} 모델을 받지 못했습니다'),
              content: Text(transFailMessage(fail)),
              actions: [
                TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('닫기')),
                FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('다시 시도')),
              ],
            ),
          );
          if (retry != true || !mounted) {
            await _refreshHave();
            return false;
          }
        }
      }
    } finally {
      if (mounted) setState(() => _busy = wasBusy);
    }
    await _refreshHave();
    return true;
  }

  Future<bool> _ensureModels() async {
    final need = await TranslateService.missing(modelsNeeded(_src, _tgt));
    return _downloadWithConfirm(need);
  }

  /// 언어를 고른다. 안 받은 언어면 그 자리에서 받고, 받았으면 이어서 번역한다.
  Future<void> _pick(bool isSrc, TLang l) async {
    final have = _have[l.code] ?? await TranslateService.isDownloaded(l);
    if (!have) {
      if (!await _downloadWithConfirm([l])) return;
    }
    if (!mounted) return;
    setState(() => isSrc ? _src = l : _tgt = l);
    if (!have && _src.code != _tgt.code) _run();
  }

  Future<void> _openManage() async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const TranslateModelsScreen()));
    _refreshHave();
  }

  Future<void> _run() async {
    if (_busy) return;
    if (_src.code == _tgt.code) {
      _msg('원문과 번역할 언어가 같습니다. 다른 언어를 골라 주세요');
      return;
    }
    setState(() {
      _busy = true;
      _status = '준비 중';
    });
    try {
      await TranslateService.savePrefs(TranslatePrefs(source: _src.code, target: _tgt.code));
      if (!await _ensureModels()) return;
      setState(() => _status = '번역 중 (0/${_paras.length})');
      final r = await TranslateService.translate(_paras, _src, _tgt, onProgress: (d, t) {
        if (mounted) setState(() => _status = '번역 중 ($d/$t)');
      });
      if (!mounted) return;
      setState(() {
        _result = r;
        _showOriginal = false;
      });
    } catch (_) {
      if (mounted) _msg('번역하지 못했습니다. 잠시 뒤 다시 시도해 주세요');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String get _shown => _showOriginal ? joinParagraphs(_paras) : joinParagraphs(_result ?? const []);

  Future<void> _saveTxt(bool both) async {
    final text = buildTranslationTxt(_paras, _result ?? const [], both: both);
    // BOM을 붙여야 윈도우 메모장에서도 한글이 깨지지 않는다
    final bytes = Uint8List.fromList([0xEF, 0xBB, 0xBF, ...utf8.encode(text)]);
    try {
      final uri = await VaultAuth.external(() => FilePicker.saveFile(
          fileName: both ? '번역_원문포함.txt' : '번역.txt', bytes: bytes, mimeType: 'text/plain'));
      if (uri != null && mounted) _msg('TXT 저장 완료');
    } catch (_) {
      if (mounted) _msg('저장하지 못했습니다. 다시 시도해 주세요');
    }
  }

  Widget _picker(String label, TLang v, ValueChanged<TLang> on) => Expanded(
        child: DropdownButtonFormField<TLang>(
          initialValue: v,
          key: ValueKey('$label${v.code}'),
          isExpanded: true,
          decoration: InputDecoration(labelText: label, isDense: true),
          selectedItemBuilder: (_) => [for (final l in kTranslateLangs) Text(l.label, overflow: TextOverflow.ellipsis)],
          items: [
            for (final l in kTranslateLangs)
              DropdownMenuItem(
                value: l,
                child: Row(children: [
                  Expanded(child: Text(l.label)),
                  Text(
                    _have.isEmpty ? '' : (_have[l.code] == true ? '받음 ✓' : '안 받음'),
                    style: TextStyle(
                        fontSize: 12,
                        color: _have[l.code] == true ? Colors.green.shade700 : AppColors.muted),
                  ),
                ]),
              ),
          ],
          onChanged: _busy ? null : (l) => on(l!),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final hasResult = _result != null;
    return Scaffold(
      appBar: AppBar(
        title: const Text('번역'),
        actions: [
          IconButton(tooltip: '번역 언어 관리', icon: const Icon(Icons.language_rounded), onPressed: _busy ? null : _openManage),
          if (hasResult) ...[
            IconButton(
              tooltip: '복사',
              icon: const Icon(Icons.copy),
              onPressed: () {
                Clipboard.setData(ClipboardData(text: _shown));
                _msg('복사했습니다');
              },
            ),
            PopupMenuButton<bool>(
              tooltip: 'TXT 저장',
              icon: const Icon(Icons.save_alt_rounded),
              onSelected: _saveTxt,
              itemBuilder: (_) => const [
                PopupMenuItem(value: false, child: Text('TXT 저장 (번역만)')),
                PopupMenuItem(value: true, child: Text('TXT 저장 (원문과 번역)')),
              ],
            ),
          ],
        ],
      ),
      body: _paras.isEmpty
          ? const Center(child: Text('번역할 글자가 없습니다'))
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
              children: [
                Row(children: [
                  _picker('원문 언어', _src, (l) => _pick(true, l)),
                  const Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: Icon(Icons.arrow_forward_rounded)),
                  _picker('번역할 언어', _tgt, (l) => _pick(false, l)),
                ]),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    onPressed: _busy ? null : _openManage,
                    icon: const Icon(Icons.download_for_offline_outlined, size: 18),
                    label: Text('언어 관리 (받은 언어 ${_have.values.where((v) => v).length}개)'),
                  ),
                ),
                Text('${_paras.length}개 문단을 묶어 번역합니다. 번역은 기기 안에서 이뤄지고, 처음 한 번만 모델을 받습니다.',
                    style: const TextStyle(color: AppColors.muted, fontSize: 13)),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: _busy ? null : _run,
                  icon: const Icon(Icons.translate_rounded),
                  label: Text(hasResult ? '다시 번역' : '번역하기'),
                ),
                if (_busy) ...[
                  const SizedBox(height: 12),
                  const LinearProgressIndicator(),
                  const SizedBox(height: 6),
                  Text(_status, style: const TextStyle(color: AppColors.muted)),
                ],
                if (hasResult) ...[
                  const SizedBox(height: 16),
                  SegmentedButton<bool>(
                    segments: const [
                      ButtonSegment(value: false, label: Text('번역')),
                      ButtonSegment(value: true, label: Text('원문')),
                    ],
                    selected: {_showOriginal},
                    onSelectionChanged: (s) => setState(() => _showOriginal = s.first),
                  ),
                  const SizedBox(height: 12),
                  SelectableText(_shown.isEmpty ? '번역된 글자가 없습니다' : _shown,
                      style: const TextStyle(fontSize: 16, height: 1.6)),
                ],
              ],
            ),
    );
  }
}
