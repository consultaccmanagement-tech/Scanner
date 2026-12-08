import 'dart:io';

import 'package:flutter/material.dart';
import 'package:google_mlkit_document_scanner/google_mlkit_document_scanner.dart';
import 'package:image_picker/image_picker.dart';

import 'imaging.dart';
import 'store.dart';

/// Opens the camera scanner (automatic edge detection, straightening,
/// filters, many pages, and gallery import). Returns number of pages added.
Future<int> scanWithCamera(BuildContext context) async {
  final scanner = DocumentScanner(
    options: DocumentScannerOptions(pageLimit: 100, mode: ScannerMode.full, isGalleryImport: true),
  );
  try {
    final r = await scanner.scanDocument();
    final imgs = r.images ?? [];
    for (final p in imgs) {
      await AppState.I.addImageFile(p);
    }
    return imgs.length;
  } catch (e) {
    final msg = e.toString();
    if (!msg.toLowerCase().contains('cancel') && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Scanner could not start. Make sure Google Play services is up to date.\n$msg'),
          duration: const Duration(seconds: 6)));
    }
    return 0;
  } finally {
    scanner.close();
  }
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
