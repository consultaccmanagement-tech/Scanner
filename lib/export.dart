import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_file_dialog/flutter_file_dialog.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';

import 'imaging.dart';
import 'store.dart';

const docTypes = [
  '',
  'Board Resolution',
  'Members Resolution',
  'Minutes',
  'Passport',
  'IC copy',
  'KYC',
  'Form',
  'Agreement',
  'Invoice',
  'Receipt',
  'Bank document',
  'Letter',
  'Other',
];

class ExportOptions {
  String client = '';
  String docType = '';
  String remarks = '';
  String fileName = '';
  bool pdf = true;
  bool small = false;
  bool a4 = true;
  bool searchable = false;
  bool cleanBg = true;
}

/// Makes the PDF bytes from the pages.
Future<Uint8List> buildPdf(List<ScanPage> pages, ExportOptions o, {void Function(String)? progress}) async {
  final doc = pw.Document(title: o.fileName, creator: 'CoSec Scan');
  TextRecognizer? ocr;
  if (o.searchable) ocr = TextRecognizer(script: TextRecognitionScript.latin);
  try {
    for (var i = 0; i < pages.length; i++) {
      progress?.call('Preparing page ${i + 1} of ${pages.length}...');
      final p = pages[i];
      final bytes = await shrinkForExport(p.path, maxSide: o.small ? 1600 : 2600, quality: o.small ? 68 : 85, clean: o.cleanBg);
      final image = pw.MemoryImage(bytes);
      final iw = image.width!.toDouble(), ih = image.height!.toDouble();
      final format = o.a4 ? PdfPageFormat.a4 : PdfPageFormat(PdfPageFormat.a4.width, PdfPageFormat.a4.width * ih / iw);
      // Fit picture on the page.
      final s = (format.width / iw) < (format.height / ih) ? format.width / iw : format.height / ih;
      final dw = iw * s, dh = ih * s;
      final ox = (format.width - dw) / 2, oy = (format.height - dh) / 2;

      final words = <pw.Widget>[];
      if (ocr != null) {
        progress?.call('Reading text on page ${i + 1}...');
        final r = await ocr.processImage(InputImage.fromFilePath(p.path));
        // OCR coordinates are in the original picture; scale to the export size.
        final orig = await decodeSize(p.path);
        final k = s * iw / orig.width;
        for (final b in r.blocks) {
          for (final l in b.lines) {
            final t = l.text.replaceAll(RegExp(r'[^\x20-\x7E]'), ' ');
            if (t.trim().isEmpty) continue;
            final bb = l.boundingBox;
            words.add(pw.Positioned(
              left: ox + bb.left * k,
              top: oy + bb.top * k,
              child: pw.Text(t,
                  style: pw.TextStyle(fontSize: (bb.height * k * 0.8).clamp(3, 60), renderingMode: PdfTextRenderingMode.invisible)),
            ));
          }
        }
      }
      doc.addPage(pw.Page(
        pageFormat: format,
        margin: pw.EdgeInsets.zero,
        build: (_) => pw.Stack(children: [
          pw.Positioned(left: ox, top: oy, child: pw.Image(image, width: dw, height: dh)),
          ...words,
        ]),
      ));
    }
  } finally {
    ocr?.close();
  }
  return doc.save();
}

Future<Size> decodeSize(String path) async {
  final im = await decodeImageFromList(await File(path).readAsBytes());
  return Size(im.width.toDouble(), im.height.toDouble());
}

/// Writes the output into the app's own "My documents" (filed by client) and
/// returns the files made.
Future<List<File>> writeOutput(List<ScanPage> pages, ExportOptions o, {void Function(String)? progress}) async {
  final folder = Directory(
      '${AppState.I.docsDir.path}/${o.client.trim().isEmpty ? 'General' : safeFileName(o.client)}')
    ..createSync(recursive: true);
  final base = safeFileName(o.fileName);
  String unique(String ext) {
    var f = '${folder.path}/$base.$ext';
    var n = 2;
    while (File(f).existsSync()) {
      f = '${folder.path}/$base ($n).$ext';
      n++;
    }
    return f;
  }

  if (o.pdf) {
    final bytes = await buildPdf(pages, o, progress: progress);
    final f = File(unique('pdf'));
    await f.writeAsBytes(bytes);
    return [f];
  }
  final out = <File>[];
  for (var i = 0; i < pages.length; i++) {
    progress?.call('Saving picture ${i + 1} of ${pages.length}...');
    final bytes = await shrinkForExport(pages[i].path, maxSide: o.small ? 1600 : 3000, quality: o.small ? 70 : 90, clean: o.cleanBg);
    final name = pages.length == 1 ? base : '$base - page ${i + 1}';
    var path = '${folder.path}/$name.jpg';
    var n = 2;
    while (File(path).existsSync()) {
      path = '${folder.path}/$name ($n).jpg';
      n++;
    }
    final f = File(path);
    await f.writeAsBytes(bytes);
    out.add(f);
  }
  return out;
}

Future<void> shareFiles(List<File> files, {String? text}) async {
  await SharePlus.instance.share(ShareParams(
    files: [for (final f in files) XFile(f.path, mimeType: f.path.endsWith('.pdf') ? 'application/pdf' : 'image/jpeg')],
    text: text,
  ));
}

/// Lets the person choose where on the phone to keep a copy (Downloads, Drive...).
Future<int> saveToPhone(List<File> files) async {
  if (files.length == 1) {
    final r = await FlutterFileDialog.saveFile(
        params: SaveFileDialogParams(sourceFilePath: files.first.path, fileName: files.first.uri.pathSegments.last));
    return r == null ? 0 : 1;
  }
  final dir = await FlutterFileDialog.pickDirectory();
  if (dir == null) return 0;
  var n = 0;
  for (final f in files) {
    final name = f.uri.pathSegments.last;
    final r = await FlutterFileDialog.saveFileToDirectory(
        directory: dir,
        data: await f.readAsBytes(),
        mimeType: name.endsWith('.pdf') ? 'application/pdf' : 'image/jpeg',
        fileName: name.replaceAll(RegExp(r'\.\w+$'), ''),
        replace: false);
    if (r != null) n++;
  }
  return n;
}
