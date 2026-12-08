import 'dart:io';

import 'package:flutter/material.dart';
import 'package:google_mlkit_document_scanner/google_mlkit_document_scanner.dart';
import 'package:image_picker/image_picker.dart';

import 'imaging.dart';
import 'store.dart';

/// Opens the camera scanner (automatic edge detection, straightening,
/// filters, many pages, and gallery import). Returns number of pages added.
/// If Google's scanner cannot start, offers the simple camera instead.
Future<int> scanWithCamera(BuildContext context) async {
  final scanner = DocumentScanner(
    options: DocumentScannerOptions(pageLimit: 50, mode: ScannerMode.full, isGalleryImport: true),
  );
  String? problem;
  try {
    final r = await scanner.scanDocument();
    final imgs = r.images ?? [];
    for (final p in imgs) {
      await AppState.I.addImageFile(p);
    }
    return imgs.length;
  } catch (e) {
    final msg = e.toString().toLowerCase();
    if (msg.contains('cancel')) return 0;
    problem = e.toString();
  } finally {
    scanner.close();
  }
  if (!context.mounted) return 0;
  final choice = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Auto scanner not ready'),
      content: const Text(
          "Google's auto scanner could not start on this phone. The first time, it may still be downloading. "
          'Please check your internet, wait a minute and try again.\n\n'
          'Or use the simple camera now. You can crop each page afterwards with Edit > Crop.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, 'details'), child: const Text('Details')),
        TextButton(onPressed: () => Navigator.pop(ctx, 'retry'), child: const Text('Try again')),
        FilledButton(onPressed: () => Navigator.pop(ctx, 'simple'), child: const Text('Simple camera')),
      ],
    ),
  );
  if (!context.mounted) return 0;
  if (choice == 'retry') return scanWithCamera(context);
  if (choice == 'simple') return simpleCamera(context);
  if (choice == 'details') {
    await showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
              title: const Text('Technical details'),
              content: SingleChildScrollView(child: SelectableText(problem ?? '')),
              actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close'))],
            ));
  }
  return 0;
}

/// Plain camera: one photo at a time, asks whether to take another.
Future<int> simpleCamera(BuildContext context) async {
  var n = 0;
  while (true) {
    final x = await ImagePicker().pickImage(source: ImageSource.camera);
    if (x == null) break;
    final bytes = await normalizeFile(x.path);
    final path = AppState.I.newWorkPath('jpg');
    await File(path).writeAsBytes(bytes);
    AppState.I.pages.add(ScanPage(path));
    AppState.I.changed();
    n++;
    if (!context.mounted) break;
    final more = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
              title: Text('$n page${n == 1 ? '' : 's'} taken'),
              content: const Text('Take another page?'),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Done')),
                FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Next page')),
              ],
            ));
    if (more != true) break;
  }
  return n;
}

/// Adds photos from the gallery as they are (no edge detection).
Future<int> importFromGallery(BuildContext context) async {
  final list = await ImagePicker().pickMultiImage();
  for (final x in list) {
    final bytes = await normalizeFile(x.path);
    final path = AppState.I.newWorkPath('jpg');
    await File(path).writeAsBytes(bytes);
    AppState.I.pages.add(ScanPage(path));
  }
  AppState.I.changed();
  return list.length;
}
