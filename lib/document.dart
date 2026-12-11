import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import 'editor.dart';
import 'export.dart';
import 'imaging.dart';
import 'passport.dart';
import 'scan_actions.dart';
import 'store.dart';
import 'warp.dart';

/// Shows the pages of the current scan: reorder, rotate, filter, edit, save.
class DocumentScreen extends StatefulWidget {
  const DocumentScreen({super.key});
  @override
  State<DocumentScreen> createState() => _DocumentScreenState();
}

class _DocumentScreenState extends State<DocumentScreen> {
  final st = AppState.I;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    st.addListener(_up);
  }

  @override
  void dispose() {
    st.removeListener(_up);
    super.dispose();
  }

  void _up() => mounted ? setState(() {}) : null;

  Future<void> _run(Future<void> Function() f) async {
    setState(() => busy = true);
    try {
      await f();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Problem: $e')));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _rotate(ScanPage p, int deg) => _run(() async {
        final b = await rotateFile(p.path, deg);
        final o = await rotateFile(p.originalPath, deg);
        p.path = st.newWorkPath('jpg');
        await File(p.path).writeAsBytes(b);
        p.originalPath = st.newWorkPath('jpg');
        await File(p.originalPath).writeAsBytes(o);
        st.changed();
      });

  Future<void> _ocr(ScanPage p) async {
    String? text = p.ocrText;
    if (text == null) {
      await _run(() async {
        text = await ocrFile(p.path);
        p.ocrText = text;
      });
    }
    if (!mounted || text == null) return;
    showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
              title: const Text('Text on this page'),
              content: SizedBox(
                  width: double.maxFinite,
                  child: SingleChildScrollView(child: SelectableText(text!.isEmpty ? '(No text found)' : text!))),
              actions: [
                TextButton(
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: text!));
                      Navigator.pop(ctx);
                      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Text copied')));
                    },
                    child: const Text('Copy')),
                TextButton(
                    onPressed: () => SharePlus.instance.share(ShareParams(text: text!)), child: const Text('Share')),
                TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
              ],
            ));
  }

  void _pageMenu(int i) {
    final p = st.pages[i];
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Wrap(children: [
          ListTile(
              leading: const Icon(Icons.edit),
              title: const Text('Edit: crop, text, sign, stamp, date stamp'),
              onTap: () {
                Navigator.pop(ctx);
                Navigator.push(context, MaterialPageRoute(builder: (_) => EditorScreen(page: p)));
              }),
          ListTile(
              leading: const Icon(Icons.auto_fix_high),
              title: const Text('Filter: magic colour, B&W, grayscale'),
              onTap: () {
                Navigator.pop(ctx);
                Navigator.push(context, MaterialPageRoute(builder: (_) => FilterScreen(start: i)));
              }),
          ListTile(
              leading: const Icon(Icons.transform),
              title: const Text('Straighten (4 points, or 6 for a bent passport)'),
              onTap: () async {
                Navigator.pop(ctx);
                final out = await Navigator.push<String>(
                    context, MaterialPageRoute(builder: (_) => StraightenScreen(path: p.originalPath, sixPoints: false)));
                if (out != null) {
                  p.path = out;
                  p.originalPath = out;
                  p.filter = 'Original';
                  p.ocrText = null;
                  st.changed();
                }
              }),
          ListTile(
              leading: const Icon(Icons.rotate_right),
              title: const Text('Rotate right'),
              onTap: () {
                Navigator.pop(ctx);
                _rotate(p, 90);
              }),
          ListTile(
              leading: const Icon(Icons.rotate_left),
              title: const Text('Rotate left'),
              onTap: () {
                Navigator.pop(ctx);
                _rotate(p, -90);
              }),
          ListTile(
              leading: const Icon(Icons.text_snippet_outlined),
              title: const Text('Copy text from page (OCR)'),
              onTap: () {
                Navigator.pop(ctx);
                _ocr(p);
              }),
          ListTile(
              leading: const Icon(Icons.delete_outline, color: Colors.red),
              title: const Text('Delete page'),
              onTap: () {
                Navigator.pop(ctx);
                st.pages.removeAt(i);
                st.changed();
              }),
        ]),
      ),
    );
  }

  Future<void> _addMore() async {
    final r = await showModalBottomSheet<String>(
        context: context,
        showDragHandle: true,
        builder: (ctx) => SafeArea(
              child: Wrap(children: [
                ListTile(
                    leading: const Icon(Icons.document_scanner),
                    title: const Text('Scan more pages'),
                    onTap: () => Navigator.pop(ctx, 'scan')),
                ListTile(
                    leading: const Icon(Icons.photo_library),
                    title: const Text('Add photos from gallery'),
                    onTap: () => Navigator.pop(ctx, 'gallery')),
                ListTile(
                    leading: const Icon(Icons.badge),
                    title: const Text('Passport / IC'),
                    onTap: () => Navigator.pop(ctx, 'kyc')),
              ]),
            ));
    if (!mounted || r == null) return;
    if (r == 'scan') await scanWithCamera(context);
    if (r == 'gallery' && mounted) await importFromGallery(context);
    if (r == 'kyc' && mounted) await Navigator.push(context, MaterialPageRoute(builder: (_) => const KycScreen()));
  }

  @override
  Widget build(BuildContext context) {
    final pages = st.pages;
    return Scaffold(
      appBar: AppBar(
        title: Text('${pages.length} page${pages.length == 1 ? '' : 's'}'),
        actions: [
          IconButton(
              tooltip: 'Filter all pages',
              onPressed: pages.isEmpty
                  ? null
                  : () => Navigator.push(context, MaterialPageRoute(builder: (_) => const FilterScreen(start: 0))),
              icon: const Icon(Icons.auto_fix_high)),
        ],
      ),
      body: Stack(children: [
        pages.isEmpty
            ? const Center(child: Text('No pages. Tap "Add pages".'))
            : ReorderableListView.builder(
                padding: const EdgeInsets.only(bottom: 100, top: 6),
                itemCount: pages.length,
                onReorderItem: (a, b) {
                  final p = pages.removeAt(a);
                  pages.insert(b, p);
                  st.changed();
                },
                itemBuilder: (_, i) {
                  final p = pages[i];
                  return Card(
                    key: ObjectKey(p),
                    margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    child: InkWell(
                      onTap: () => _pageMenu(i),
                      child: Padding(
                        padding: const EdgeInsets.all(8),
                        child: Row(children: [
                          Container(
                            width: 90,
                            height: 120,
                            color: Colors.grey.shade200,
                            child: Image.file(File(p.path), fit: BoxFit.contain, cacheWidth: 300, key: ValueKey(p.path)),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text('Page ${i + 1}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                              const SizedBox(height: 4),
                              Text(p.filter == 'Original' ? 'Tap for options' : 'Filter: ${p.filter}',
                                  style: const TextStyle(color: Colors.black54)),
                              const SizedBox(height: 6),
                              Row(children: [
                                IconButton.filledTonal(
                                    tooltip: 'Edit',
                                    onPressed: () => Navigator.push(
                                        context, MaterialPageRoute(builder: (_) => EditorScreen(page: p))),
                                    icon: const Icon(Icons.edit)),
                                IconButton(tooltip: 'Rotate', onPressed: () => _rotate(p, 90), icon: const Icon(Icons.rotate_right)),
                                IconButton(
                                    tooltip: 'Delete',
                                    onPressed: () {
                                      pages.removeAt(i);
                                      st.changed();
                                    },
                                    icon: const Icon(Icons.delete_outline)),
                              ]),
                            ]),
                          ),
                          const Icon(Icons.drag_handle, color: Colors.black38),
                        ]),
                      ),
                    ),
                  );
                }),
        if (busy) const Center(child: CircularProgressIndicator()),
      ]),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(children: [
            Expanded(
                child: OutlinedButton.icon(
                    onPressed: _addMore, icon: const Icon(Icons.add), label: const Text('Add pages'))),
            const SizedBox(width: 10),
            Expanded(
                child: FilledButton.icon(
                    onPressed: pages.isEmpty
                        ? null
                        : () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SaveScreen())),
                    icon: const Icon(Icons.picture_as_pdf),
                    label: const Text('Save / Share'))),
          ]),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Filters
// ---------------------------------------------------------------------------

class FilterScreen extends StatefulWidget {
  const FilterScreen({super.key, required this.start});
  final int start;
  @override
  State<FilterScreen> createState() => _FilterScreenState();
}

class _FilterScreenState extends State<FilterScreen> {
  late int index = widget.start;
  String chosen = 'Original';
  final Map<String, Uint8List> previews = {};
  bool busy = false;

  ScanPage get page => AppState.I.pages[index];

  @override
  void initState() {
    super.initState();
    chosen = page.filter;
    _preview(chosen);
  }

  Future<void> _preview(String f) async {
    setState(() {
      chosen = f;
      busy = true;
    });
    final key = '$index|$f';
    if (!previews.containsKey(key)) {
      previews[key] = await filterFile(page.originalPath, f, maxSide: 1000);
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> _apply(bool all) async {
    setState(() => busy = true);
    final list = all ? AppState.I.pages : [page];
    for (final p in list) {
      final bytes = await filterFile(p.originalPath, chosen);
      p.path = AppState.I.newWorkPath('jpg');
      await File(p.path).writeAsBytes(bytes);
      p.filter = chosen;
      p.ocrText = null;
    }
    AppState.I.changed();
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final bytes = previews['$index|$chosen'];
    final n = AppState.I.pages.length;
    return Scaffold(
      appBar: AppBar(title: Text('Filter - page ${index + 1} of $n')),
      body: Column(children: [
        Expanded(
          child: Stack(children: [
            Container(
              color: Colors.grey.shade300,
              alignment: Alignment.center,
              child: bytes == null ? null : Image.memory(bytes, gaplessPlayback: true),
            ),
            if (busy) const Center(child: CircularProgressIndicator()),
            if (n > 1) ...[
              Positioned(
                  left: 4,
                  top: 0,
                  bottom: 0,
                  child: IconButton.filledTonal(
                      onPressed: index == 0
                          ? null
                          : () {
                              index--;
                              _preview(chosen);
                            },
                      icon: const Icon(Icons.chevron_left))),
              Positioned(
                  right: 4,
                  top: 0,
                  bottom: 0,
                  child: IconButton.filledTonal(
                      onPressed: index == n - 1
                          ? null
                          : () {
                              index++;
                              _preview(chosen);
                            },
                      icon: const Icon(Icons.chevron_right))),
            ],
          ]),
        ),
        SizedBox(
          height: 56,
          child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.all(8), children: [
            for (final f in filterNames)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ChoiceChip(label: Text(f), selected: chosen == f, onSelected: busy ? null : (_) => _preview(f)),
              ),
          ]),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
            child: Row(children: [
              Expanded(
                  child: OutlinedButton(onPressed: busy ? null : () => _apply(false), child: const Text('Apply to this page'))),
              const SizedBox(width: 10),
              Expanded(child: FilledButton(onPressed: busy ? null : () => _apply(true), child: const Text('Apply to all pages'))),
            ]),
          ),
        ),
      ]),
    );
  }
}

// ---------------------------------------------------------------------------
// Save / share
// ---------------------------------------------------------------------------

class SaveScreen extends StatefulWidget {
  const SaveScreen({super.key});
  @override
  State<SaveScreen> createState() => _SaveScreenState();
}

class _SaveScreenState extends State<SaveScreen> {
  final o = ExportOptions();
  late final clientCtl = TextEditingController(text: AppState.I.suggestedClient);
  late final typeCtl = TextEditingController(text: AppState.I.suggestedDocType);
  final remarksCtl = TextEditingController();
  late final nameCtl = TextEditingController();
  bool nameTouched = false;
  String? status;
  List<File>? made;

  @override
  void initState() {
    super.initState();
    final last = AppState.I.prefs.getString('lastClient') ?? '';
    if (clientCtl.text.isEmpty && last.isNotEmpty) {
      // Not filled in automatically: offered as a suggestion chip instead.
    }
    _autoName();
  }

  void _autoName() {
    if (nameTouched) return;
    final parts = [clientCtl.text.trim(), typeCtl.text.trim(), remarksCtl.text.trim()].where((s) => s.isNotEmpty).toList();
    String n;
    if (AppState.I.suggestedName.isNotEmpty && clientCtl.text.trim().isEmpty) {
      n = '${AppState.I.suggestedName} - ${todayStamp()}';
    } else if (parts.isEmpty) {
      n = safeFileName('');
    } else {
      n = '${parts.join(' - ')} - ${todayStamp()}';
    }
    nameCtl.text = n;
  }

  Future<List<File>?> _make() async {
    o
      ..client = clientCtl.text
      ..docType = typeCtl.text
      ..remarks = remarksCtl.text
      ..fileName = nameCtl.text;
    setState(() => status = 'Working...');
    try {
      final files = await writeOutput(AppState.I.pages, o, progress: (s) => setState(() => status = s));
      if (clientCtl.text.trim().isNotEmpty) AppState.I.prefs.setString('lastClient', clientCtl.text.trim());
      final size = files.fold<int>(0, (s, f) => s + f.lengthSync());
      setState(() {
        made = files;
        status = 'Saved in My documents (${(size / 1024 / 1024).toStringAsFixed(1)} MB).';
      });
      return files;
    } catch (e) {
      setState(() => status = 'Problem: $e');
      return null;
    }
  }

  Future<void> _share() async {
    final f = made ?? await _make();
    if (f != null) await shareFiles(f);
  }

  Future<void> _saveToPhone() async {
    final f = made ?? await _make();
    if (f == null) return;
    final n = await saveToPhone(f);
    if (mounted && n > 0) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Saved ${n == 1 ? 'the file' : '$n files'} to your phone')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final last = AppState.I.prefs.getString('lastClient') ?? '';
    void changed() {
      made = null;
      _autoName();
      setState(() {});
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Save / Share')),
      body: ListView(padding: const EdgeInsets.all(14), children: [
        const Text('All optional. Leave blank for a quick scan.', style: TextStyle(color: Colors.black54)),
        TextField(
            controller: clientCtl,
            decoration: const InputDecoration(labelText: 'Client / company (files into its own folder)'),
            onChanged: (_) => changed()),
        if (last.isNotEmpty && clientCtl.text.isEmpty)
          Align(
            alignment: Alignment.centerLeft,
            child: ActionChip(
                label: Text('Use last: $last'),
                onPressed: () {
                  clientCtl.text = last;
                  changed();
                }),
          ),
        Row(children: [
          Expanded(
              child: TextField(
                  controller: typeCtl,
                  decoration: const InputDecoration(labelText: 'Document type'),
                  onChanged: (_) => changed())),
          PopupMenuButton<String>(
            icon: const Icon(Icons.arrow_drop_down_circle_outlined),
            onSelected: (v) {
              typeCtl.text = v;
              changed();
            },
            itemBuilder: (_) => [for (final t in docTypes.where((t) => t.isNotEmpty)) PopupMenuItem(value: t, child: Text(t))],
          ),
        ]),
        TextField(
            controller: remarksCtl, decoration: const InputDecoration(labelText: 'Remarks'), onChanged: (_) => changed()),
        TextField(
            controller: nameCtl,
            decoration: const InputDecoration(labelText: 'File name'),
            onChanged: (_) {
              nameTouched = true;
              made = null;
            }),
        const SizedBox(height: 14),
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment(value: true, label: Text('PDF'), icon: Icon(Icons.picture_as_pdf)),
            ButtonSegment(value: false, label: Text('JPG pictures'), icon: Icon(Icons.image)),
          ],
          selected: {o.pdf},
          onSelectionChanged: (s) => setState(() {
            o.pdf = s.first;
            made = null;
          }),
        ),
        SwitchListTile(
            title: const Text('Clean white background'),
            subtitle: const Text('Removes grey paper tint and faint blue dots. Ink, signatures and chops stay.'),
            value: o.cleanBg,
            onChanged: (v) => setState(() {
                  o.cleanBg = v;
                  made = null;
                })),
        SwitchListTile(
            title: const Text('Smaller file (for email / WhatsApp)'),
            value: o.small,
            onChanged: (v) => setState(() {
                  o.small = v;
                  made = null;
                })),
        if (o.pdf) ...[
          SwitchListTile(
              title: const Text('A4 pages'),
              subtitle: const Text('Off = page size follows the picture'),
              value: o.a4,
              onChanged: (v) => setState(() {
                    o.a4 = v;
                    made = null;
                  })),
          SwitchListTile(
              title: const Text('Searchable PDF (OCR)'),
              subtitle: const Text('Lets you search and copy words in the PDF. English/Malay text.'),
              value: o.searchable,
              onChanged: (v) => setState(() {
                    o.searchable = v;
                    made = null;
                  })),
        ],
        const SizedBox(height: 10),
        if (status != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(status!)),
        FilledButton.icon(
            onPressed: status == 'Working...' ? null : _share,
            icon: const Icon(Icons.share),
            label: const Text('Share (WhatsApp, email, Drive...)')),
        const SizedBox(height: 8),
        OutlinedButton.icon(
            onPressed: status == 'Working...' ? null : _saveToPhone,
            icon: const Icon(Icons.save_alt),
            label: const Text('Save to phone (choose folder)')),
        const SizedBox(height: 8),
        TextButton.icon(
            onPressed: () async {
              final ok = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                        title: const Text('Finish and start a new scan?'),
                        content: const Text('The pages are cleared. Saved files stay in My documents.'),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Start new')),
                        ],
                      ));
              if (ok == true && context.mounted) {
                AppState.I.clear();
                Navigator.popUntil(context, (r) => r.isFirst);
              }
            },
            icon: const Icon(Icons.done_all),
            label: const Text('Done - start a new scan')),
      ]),
    );
  }
}
