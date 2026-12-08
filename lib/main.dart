import 'dart:io';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'document.dart';
import 'export.dart';
import 'passport.dart';
import 'scan_actions.dart';
import 'stamps.dart';
import 'store.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppState.I.init();
  runApp(const CoSecScanApp());
}

class CoSecScanApp extends StatelessWidget {
  const CoSecScanApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'CoSec Scan',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorSchemeSeed: const Color(0xFF1F3F8F), useMaterial3: true),
      home: const HomeScreen(),
    );
  }
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  @override
  void initState() {
    super.initState();
    AppState.I.addListener(_up);
  }

  void _up() => mounted ? setState(() {}) : null;

  Future<void> _openDoc() =>
      Navigator.push(context, MaterialPageRoute(builder: (_) => const DocumentScreen()));

  Future<void> _scan() async {
    final n = await scanWithCamera(context);
    if (n > 0 && mounted) await _openDoc();
  }

  Future<void> _gallery() async {
    final n = await importFromGallery(context);
    if (n > 0 && mounted) await _openDoc();
  }

  Future<void> _kyc() async {
    final ok = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => const KycScreen()));
    if (ok == true && mounted) await _openDoc();
  }

  Widget _big(IconData icon, String title, String sub, VoidCallback onTap, {bool primary = false}) {
    final cs = Theme.of(context).colorScheme;
    return Card(
      color: primary ? cs.primary : null,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Row(children: [
            Icon(icon, size: 40, color: primary ? cs.onPrimary : cs.primary),
            const SizedBox(width: 16),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title,
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: primary ? cs.onPrimary : null)),
                const SizedBox(height: 2),
                Text(sub, style: TextStyle(color: primary ? cs.onPrimary.withValues(alpha: 0.85) : Colors.black54)),
              ]),
            ),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final n = AppState.I.pages.length;
    return Scaffold(
      appBar: AppBar(title: const Text('CoSec Scan')),
      body: ListView(padding: const EdgeInsets.all(12), children: [
        if (n > 0)
          Card(
            color: Colors.amber.shade100,
            child: ListTile(
              leading: const Icon(Icons.description),
              title: Text('Continue current scan ($n page${n == 1 ? '' : 's'})'),
              trailing: const Icon(Icons.chevron_right),
              onTap: _openDoc,
            ),
          ),
        _big(Icons.document_scanner, 'Scan document',
            'Camera finds the page edges, straightens it and cleans it up. Many pages in one go.', _scan,
            primary: true),
        _big(Icons.badge, 'Passport & IC',
            'Frame guide, glare check, reads passport details, KYC copy on one A4.', _kyc),
        _big(Icons.photo_library, 'Import photos', 'Turn photos from your gallery into a PDF.', _gallery),
        _big(Icons.folder_copy, 'My documents', 'Saved PDFs and pictures, filed by client.',
            () => Navigator.push(context, MaterialPageRoute(builder: (_) => const MyDocsScreen()))),
        _big(Icons.approval, 'Signatures & stamps', 'Draw your signature, add company chops.',
            () => Navigator.push(context, MaterialPageRoute(builder: (_) => const StampsScreen()))),
      ]),
    );
  }
}

class MyDocsScreen extends StatefulWidget {
  const MyDocsScreen({super.key, this.folder});
  final Directory? folder;
  @override
  State<MyDocsScreen> createState() => _MyDocsScreenState();
}

class _MyDocsScreenState extends State<MyDocsScreen> {
  late Directory dir = widget.folder ?? AppState.I.docsDir;
  String query = '';

  List<FileSystemEntity> _items() {
    final l = dir.listSync().where((e) => e is Directory || RegExp(r'\.(pdf|jpg)$').hasMatch(e.path)).toList();
    if (query.isNotEmpty) {
      l.retainWhere((e) => e.uri.pathSegments.where((s) => s.isNotEmpty).last.toLowerCase().contains(query.toLowerCase()));
    }
    l.sort((a, b) {
      if (a is Directory && b is! Directory) return -1;
      if (b is Directory && a is! Directory) return 1;
      if (a is Directory) return a.path.toLowerCase().compareTo(b.path.toLowerCase());
      return b.statSync().modified.compareTo(a.statSync().modified);
    });
    return l;
  }

  String _name(FileSystemEntity e) => e.uri.pathSegments.where((s) => s.isNotEmpty).last;

  void _fileMenu(File f) {
    showModalBottomSheet(
        context: context,
        showDragHandle: true,
        builder: (ctx) => SafeArea(
              child: Wrap(children: [
                ListTile(title: Text(_name(f), style: const TextStyle(fontWeight: FontWeight.bold))),
                ListTile(
                    leading: const Icon(Icons.share),
                    title: const Text('Share / open with...'),
                    onTap: () {
                      Navigator.pop(ctx);
                      shareFiles([f]);
                    }),
                ListTile(
                    leading: const Icon(Icons.save_alt),
                    title: const Text('Save to phone (choose folder)'),
                    onTap: () {
                      Navigator.pop(ctx);
                      saveToPhone([f]);
                    }),
                ListTile(
                    leading: const Icon(Icons.delete_outline, color: Colors.red),
                    title: const Text('Delete'),
                    onTap: () async {
                      Navigator.pop(ctx);
                      final ok = await showDialog<bool>(
                          context: context,
                          builder: (c2) => AlertDialog(
                                title: Text('Delete "${_name(f)}"?'),
                                actions: [
                                  TextButton(onPressed: () => Navigator.pop(c2, false), child: const Text('Cancel')),
                                  TextButton(onPressed: () => Navigator.pop(c2, true), child: const Text('Delete')),
                                ],
                              ));
                      if (ok == true) {
                        f.deleteSync();
                        setState(() {});
                      }
                    }),
              ]),
            ));
  }

  @override
  Widget build(BuildContext context) {
    final items = _items();
    final df = DateFormat('dd MMM yyyy, h:mm a');
    return Scaffold(
      appBar: AppBar(title: Text(widget.folder == null ? 'My documents' : _name(dir))),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.all(8),
          child: TextField(
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search', border: OutlineInputBorder()),
            onChanged: (v) => setState(() => query = v),
          ),
        ),
        Expanded(
          child: items.isEmpty
              ? const Center(child: Text('Nothing saved yet.'))
              : ListView.builder(
                  itemCount: items.length,
                  itemBuilder: (_, i) {
                    final e = items[i];
                    if (e is Directory) {
                      final count = e.listSync().length;
                      return ListTile(
                        leading: const Icon(Icons.folder, color: Colors.amber),
                        title: Text(_name(e)),
                        subtitle: Text('$count file${count == 1 ? '' : 's'}'),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () async {
                          await Navigator.push(context, MaterialPageRoute(builder: (_) => MyDocsScreen(folder: e)));
                          setState(() {});
                        },
                      );
                    }
                    final f = e as File;
                    final st = f.statSync();
                    return ListTile(
                      leading: Icon(f.path.endsWith('.pdf') ? Icons.picture_as_pdf : Icons.image,
                          color: f.path.endsWith('.pdf') ? Colors.red : Colors.blue),
                      title: Text(_name(f)),
                      subtitle: Text('${df.format(st.modified)}  ·  ${(st.size / 1024).round()} KB'),
                      onTap: () => _fileMenu(f),
                    );
                  }),
        ),
      ]),
    );
  }
}
