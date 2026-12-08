import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// One scanned page. [path] is the current (edited) image, [originalPath] the
/// untouched capture so filters can always start from the real photo.
class ScanPage {
  ScanPage(this.path, {String? originalPath, this.ocrText})
      : originalPath = originalPath ?? path;
  String path;
  String originalPath;
  String? ocrText;
  String filter = 'Original';
}

/// The document being worked on, shared by all screens.
class AppState extends ChangeNotifier {
  AppState._();
  static final AppState I = AppState._();

  final List<ScanPage> pages = [];
  String suggestedName = '';
  String suggestedClient = '';
  String suggestedDocType = '';

  late Directory workDir;
  late Directory docsDir;
  late Directory stampsDir;
  late SharedPreferences prefs;
  int _counter = 0;

  Future<void> init() async {
    final support = await getApplicationSupportDirectory();
    final docs = await getApplicationDocumentsDirectory();
    workDir = Directory('${support.path}/work')..createSync(recursive: true);
    stampsDir = Directory('${docs.path}/Stamps')..createSync(recursive: true);
    docsDir = Directory('${docs.path}/My documents')..createSync(recursive: true);
    prefs = await SharedPreferences.getInstance();
  }

  /// A fresh file name inside the work folder (new name every time so the
  /// image cache never shows an old version).
  String newWorkPath(String ext) {
    _counter++;
    return '${workDir.path}/p${DateTime.now().microsecondsSinceEpoch}_$_counter.$ext';
  }

  Future<ScanPage> addImageFile(String srcPath, {int? at}) async {
    final dst = newWorkPath(srcPath.toLowerCase().endsWith('.png') ? 'png' : 'jpg');
    await File(srcPath).copy(dst);
    final p = ScanPage(dst);
    if (at == null) {
      pages.add(p);
    } else {
      pages.insert(at, p);
    }
    notifyListeners();
    return p;
  }

  Future<ScanPage> addImageBytes(List<int> bytes, {String ext = 'jpg'}) async {
    final dst = newWorkPath(ext);
    await File(dst).writeAsBytes(bytes);
    final p = ScanPage(dst);
    pages.add(p);
    notifyListeners();
    return p;
  }

  void changed() => notifyListeners();

  void clear() {
    pages.clear();
    suggestedName = '';
    suggestedClient = '';
    suggestedDocType = '';
    try {
      for (final f in workDir.listSync()) {
        f.deleteSync(recursive: true);
      }
    } catch (_) {}
    notifyListeners();
  }

  List<File> stamps() {
    final l = stampsDir
        .listSync()
        .whereType<File>()
        .where((f) => RegExp(r'\.(png|jpe?g)$', caseSensitive: false).hasMatch(f.path))
        .toList();
    l.sort((a, b) => b.statSync().modified.compareTo(a.statSync().modified));
    return l;
  }
}

String todayStamp() => DateFormat('yyyy-MM-dd').format(DateTime.now());

String safeFileName(String s) {
  final t = s.replaceAll(RegExp(r'[\\/:*?"<>|\n\r\t]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  return t.isEmpty ? 'Scan ${DateFormat('yyyy-MM-dd HHmm').format(DateTime.now())}' : t;
}
