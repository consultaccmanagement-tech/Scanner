import 'dart:io';
import 'dart:ui' as ui;

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:google_mlkit_document_scanner/google_mlkit_document_scanner.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';

import 'imaging.dart';
import 'store.dart';
import 'warp.dart';

// ---------------------------------------------------------------------------
// Passport MRZ (the two lines of <<< text at the bottom of the photo page)
// ---------------------------------------------------------------------------

class MrzData {
  String surname = '', givenNames = '', number = '', nationality = '', issuer = '', sex = '';
  DateTime? birth, expiry;
  bool numberOk = false, birthOk = false, expiryOk = false;

  String get fullName => [surname, givenNames].where((s) => s.isNotEmpty).join(' ');
}

int _mrzVal(String ch) {
  final c = ch.codeUnitAt(0);
  if (c >= 48 && c <= 57) return c - 48;
  if (c >= 65 && c <= 90) return c - 55;
  return 0; // '<'
}

bool _check(String field, String digit) {
  const w = [7, 3, 1];
  var sum = 0;
  for (var i = 0; i < field.length; i++) {
    sum += _mrzVal(field[i]) * w[i % 3];
  }
  return (sum % 10).toString() == digit;
}

String _digits(String s) => s
    .replaceAll('O', '0')
    .replaceAll('Q', '0')
    .replaceAll('D', '0')
    .replaceAll('I', '1')
    .replaceAll('L', '1')
    .replaceAll('Z', '2')
    .replaceAll('S', '5')
    .replaceAll('B', '8')
    .replaceAll('G', '6');

String _letters(String s) =>
    s.replaceAll('0', 'O').replaceAll('1', 'I').replaceAll('5', 'S').replaceAll('8', 'B').replaceAll('2', 'Z');

DateTime? _date(String yymmdd, {required bool future}) {
  if (!RegExp(r'^\d{6}$').hasMatch(yymmdd)) return null;
  var y = int.parse(yymmdd.substring(0, 2));
  final m = int.parse(yymmdd.substring(2, 4)), d = int.parse(yymmdd.substring(4, 6));
  final nowYY = DateTime.now().year % 100;
  if (future) {
    y += 2000;
  } else {
    y += y > nowYY ? 1900 : 2000;
  }
  if (m < 1 || m > 12 || d < 1 || d > 31) return null;
  return DateTime(y, m, d);
}

/// Finds and reads a passport MRZ in OCR text. Returns null if not found.
MrzData? parseMrz(String ocr) {
  final lines = ocr
      .toUpperCase()
      .split('\n')
      .map((l) => l.replaceAll(' ', '').replaceAll('«', '<').replaceAll('‹', '<').replaceAll(RegExp(r'[^A-Z0-9<]'), ''))
      .where((l) => l.length >= 30)
      .toList();
  String? l1, l2;
  for (var i = 0; i < lines.length; i++) {
    final l = lines[i];
    if (l.startsWith('P') && l.contains('<<') && i + 1 < lines.length) {
      l1 = l;
      l2 = lines[i + 1];
      break;
    }
  }
  // Second chance: line 2 recognisable by digits and many '<'.
  if (l1 == null) {
    final cands = lines.where((l) => l.length >= 40).toList();
    if (cands.length >= 2) {
      l1 = cands[cands.length - 2];
      l2 = cands.last;
    }
  }
  if (l1 == null || l2 == null) return null;
  l1 = l1.padRight(44, '<').substring(0, 44);
  l2 = l2.padRight(44, '<').substring(0, 44);
  final m = MrzData();
  m.issuer = _letters(l1.substring(2, 5)).replaceAll('<', '');
  final names = l1.substring(5).split('<<');
  m.surname = _letters(names.first).replaceAll('<', ' ').trim();
  m.givenNames = names.length > 1
      ? _letters(names.sublist(1).join(' ')).replaceAll('<', ' ').replaceAll(RegExp(r'\s+'), ' ').trim()
      : '';
  final numRaw = l2.substring(0, 9);
  final numCd = _digits(l2.substring(9, 10));
  m.number = numRaw.replaceAll('<', '');
  m.numberOk = _check(numRaw, numCd);
  m.nationality = _letters(l2.substring(10, 13)).replaceAll('<', '');
  final dob = _digits(l2.substring(13, 19));
  m.birth = _date(dob, future: false);
  m.birthOk = _check(dob, _digits(l2.substring(19, 20)));
  m.sex = l2.substring(20, 21).replaceAll('<', '');
  final exp = _digits(l2.substring(21, 27));
  m.expiry = _date(exp, future: true);
  m.expiryOk = _check(exp, _digits(l2.substring(27, 28)));
  if (m.surname.isEmpty && m.number.isEmpty) return null;
  return m;
}

Future<String> ocrFile(String path) async {
  final r = TextRecognizer(script: TextRecognitionScript.latin);
  try {
    final t = await r.processImage(InputImage.fromFilePath(path));
    return t.text;
  } finally {
    r.close();
  }
}

// ---------------------------------------------------------------------------
// Camera with a frame guide
// ---------------------------------------------------------------------------

enum CardKind { passport, icFront, icBack }

extension CardKindX on CardKind {
  String get label => switch (this) {
        CardKind.passport => 'Passport photo page',
        CardKind.icFront => 'IC front',
        CardKind.icBack => 'IC back',
      };
  double get ratio => this == CardKind.passport ? 125 / 88 : 85.6 / 54;
  String get hint => switch (this) {
        CardKind.passport => 'Open the passport at the photo page. Fit the page inside the frame, with the two code lines at the bottom.',
        _ => 'Place the card on a dark table and fit it inside the frame.',
      };
}

/// Opens the camera with a frame guide; returns the cropped picture path.
class FrameCameraScreen extends StatefulWidget {
  const FrameCameraScreen({super.key, required this.kind});
  final CardKind kind;
  @override
  State<FrameCameraScreen> createState() => _FrameCameraScreenState();
}

class _FrameCameraScreenState extends State<FrameCameraScreen> {
  CameraController? cam;
  String? error;
  bool busy = false;
  FlashMode flash = FlashMode.off;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    try {
      final cams = await availableCameras();
      final back = cams.firstWhere((c) => c.lensDirection == CameraLensDirection.back, orElse: () => cams.first);
      final c = CameraController(back, ResolutionPreset.veryHigh, enableAudio: false);
      await c.initialize();
      await c.setFlashMode(FlashMode.off);
      try {
        await c.setFocusMode(FocusMode.auto);
      } catch (_) {}
      if (!mounted) return;
      setState(() => cam = c);
    } catch (e) {
      setState(() => error = 'Camera not available: $e');
    }
  }

  @override
  void dispose() {
    cam?.dispose();
    super.dispose();
  }

  /// Frame rectangle as fractions of the preview box.
  Rect _frame(Size box) {
    final r = widget.kind.ratio; // width / height (landscape card)
    var w = box.width * 0.9;
    var h = w / r;
    if (h > box.height * 0.8) {
      h = box.height * 0.8;
      w = h * r;
    }
    return Rect.fromCenter(center: box.center(Offset.zero), width: w, height: h);
  }

  Future<void> _shoot(Size box) async {
    if (cam == null || busy) return;
    setState(() => busy = true);
    try {
      final x = await cam!.takePicture();
      final f = _frame(box);
      // A small margin so edges are never cut off.
      const m = 0.025;
      final bytes = await cropFraction(x.path, (f.left / box.width - m).clamp(0, 1), (f.top / box.height - m).clamp(0, 1),
          (f.width / box.width + 2 * m).clamp(0, 1), (f.height / box.height + 2 * m).clamp(0, 1));
      final out = AppState.I.newWorkPath('jpg');
      await File(out).writeAsBytes(bytes);
      final glare = await glareFraction(out);
      if (!mounted) return;
      if (glare > 0.02) {
        final keep = await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
                  title: const Text('Glare found'),
                  content: Text(
                      'About ${(glare * 100).round()}% of the picture is shiny glare, which can hide details. Tilt the ${widget.kind == CardKind.passport ? 'passport' : 'card'} slightly or move away from the light, keep flash off, and try again.'),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Retake')),
                    TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Use anyway')),
                  ],
                ));
        if (keep != true) {
          setState(() => busy = false);
          return;
        }
      }
      if (mounted) Navigator.pop(context, out);
    } catch (e) {
      setState(() {
        busy = false;
        error = 'Could not take picture: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(widget.kind.label),
        actions: [
          IconButton(
            tooltip: 'Flash',
            icon: Icon(flash == FlashMode.off ? Icons.flash_off : Icons.flash_on),
            onPressed: cam == null
                ? null
                : () async {
                    flash = flash == FlashMode.off ? FlashMode.always : FlashMode.off;
                    await cam!.setFlashMode(flash);
                    setState(() {});
                  },
          ),
        ],
      ),
      body: error != null
          ? Center(child: Text(error!, style: const TextStyle(color: Colors.white)))
          : cam == null
              ? const Center(child: CircularProgressIndicator())
              : Column(children: [
                  Padding(
                    padding: const EdgeInsets.all(10),
                    child: Text(widget.kind.hint, style: const TextStyle(color: Colors.white), textAlign: TextAlign.center),
                  ),
                  Expanded(
                    child: Center(
                      child: AspectRatio(
                        // Phone held upright: preview is taller than wide.
                        aspectRatio: 1 / cam!.value.aspectRatio,
                        child: LayoutBuilder(builder: (ctx, cons) {
                          final box = Size(cons.maxWidth, cons.maxHeight);
                          final f = _frame(box);
                          return GestureDetector(
                            onTapUp: (d) {
                              try {
                                cam!.setFocusPoint(Offset(d.localPosition.dx / box.width, d.localPosition.dy / box.height));
                              } catch (_) {}
                            },
                            child: Stack(fit: StackFit.expand, children: [
                              CameraPreview(cam!),
                              CustomPaint(painter: _FramePainter(f, widget.kind == CardKind.passport)),
                              Positioned(
                                bottom: 12,
                                left: 0,
                                right: 0,
                                child: Center(
                                  child: FloatingActionButton.large(
                                    onPressed: busy ? null : () => _shoot(box),
                                    child: busy ? const CircularProgressIndicator() : const Icon(Icons.camera_alt),
                                  ),
                                ),
                              ),
                            ]),
                          );
                        }),
                      ),
                    ),
                  ),
                  const Padding(
                    padding: EdgeInsets.all(8),
                    child: Text('Tap the screen to focus. Keep the flash off to avoid glare.',
                        style: TextStyle(color: Colors.white70, fontSize: 12)),
                  ),
                ]),
    );
  }
}

class _FramePainter extends CustomPainter {
  _FramePainter(this.frame, this.passport);
  final Rect frame;
  final bool passport;
  @override
  void paint(Canvas c, Size size) {
    final outside = Path.combine(PathOperation.difference, Path()..addRect(Offset.zero & size),
        Path()..addRRect(RRect.fromRectAndRadius(frame, const Radius.circular(12))));
    c.drawPath(outside, Paint()..color = Colors.black54);
    final p = Paint()
      ..color = Colors.greenAccent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3;
    c.drawRRect(RRect.fromRectAndRadius(frame, const Radius.circular(12)), p);
    if (passport) {
      // Show where the two code lines should sit.
      final mrz = Rect.fromLTWH(frame.left + 8, frame.bottom - frame.height * 0.2, frame.width - 16, frame.height * 0.16);
      c.drawRect(mrz, p..strokeWidth = 1.5..color = Colors.greenAccent.withValues(alpha: 0.7));
      final tp = TextPainter(
          text: const TextSpan(text: 'P<MYS  <<<<<<<<  code lines here', style: TextStyle(color: Colors.greenAccent, fontSize: 11)),
          textDirection: ui.TextDirection.ltr)
        ..layout();
      tp.paint(c, Offset(mrz.left + 6, mrz.top + (mrz.height - tp.height) / 2));
    }
  }

  @override
  bool shouldRepaint(covariant _FramePainter old) => old.frame != frame;
}

// ---------------------------------------------------------------------------
// Passport / IC (KYC) screen
// ---------------------------------------------------------------------------

class KycScreen extends StatefulWidget {
  const KycScreen({super.key});
  @override
  State<KycScreen> createState() => _KycScreenState();
}

class _KycScreenState extends State<KycScreen> {
  final Map<CardKind, String> shots = {};
  MrzData? mrz;
  bool reading = false;
  bool working = false;
  final nameCtl = TextEditingController();
  final numCtl = TextEditingController();
  final natCtl = TextEditingController();
  final dobCtl = TextEditingController();
  final expCtl = TextEditingController();
  final df = DateFormat('dd MMM yyyy');

  Future<void> _capture(CardKind k, String how) async {
    String? path;
    if (how == 'camera') {
      path = await Navigator.push<String>(context, MaterialPageRoute(builder: (_) => FrameCameraScreen(kind: k)));
    } else if (how == 'auto') {
      // Google's edge-detecting scanner, one page.
      try {
        final s = DocumentScanner(
            options: DocumentScannerOptions(pageLimit: 1, mode: ScannerMode.filter, isGalleryImport: true));
        final r = await s.scanDocument();
        s.close();
        if (r.images != null && r.images!.isNotEmpty) {
          path = AppState.I.newWorkPath('jpg');
          await File(r.images!.first).copy(path);
        }
      } catch (e) {
        if (!e.toString().toLowerCase().contains('cancel')) {
          _snack('Auto scanner not ready yet. Please use Frame camera, or try again in a minute.');
        }
      }
    } else {
      final x = await ImagePicker().pickImage(source: how == 'photo6' ? ImageSource.camera : ImageSource.gallery);
      if (x != null) {
        path = AppState.I.newWorkPath('jpg');
        await File(path).writeAsBytes(await normalizeFile(x.path, maxSide: 2600));
        if (how == 'photo6' && mounted) {
          path = await Navigator.push<String>(
              context,
              MaterialPageRoute(
                  builder: (_) => StraightenScreen(path: path!, sixPoints: k == CardKind.passport, passport: k == CardKind.passport)));
        }
      }
    }
    if (path == null || !mounted) return;
    setState(() => shots[k] = path!);
    if (k == CardKind.passport) await _readMrz(path);
  }

  Future<void> _straighten(CardKind k) async {
    final out = await Navigator.push<String>(
        context,
        MaterialPageRoute(
            builder: (_) => StraightenScreen(path: shots[k]!, sixPoints: k == CardKind.passport, passport: k == CardKind.passport)));
    if (out == null || !mounted) return;
    setState(() => shots[k] = out);
    if (k == CardKind.passport) await _readMrz(out);
  }

  Future<void> _readMrz(String path) async {
    setState(() => reading = true);
    try {
      final text = await ocrFile(path);
      final m = parseMrz(text);
      setState(() {
        mrz = m;
        if (m != null) {
          nameCtl.text = m.fullName;
          numCtl.text = m.number;
          natCtl.text = m.nationality;
          dobCtl.text = m.birth == null ? '' : df.format(m.birth!);
          expCtl.text = m.expiry == null ? '' : df.format(m.expiry!);
        }
      });
      if (m == null) _snack('Could not read the passport code lines. You can type the details yourself.');
    } catch (e) {
      _snack('Reading failed: $e');
    } finally {
      if (mounted) setState(() => reading = false);
    }
  }

  void _snack(String s) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));

  String _suggestName() {
    final n = nameCtl.text.trim();
    final hasPass = shots.containsKey(CardKind.passport);
    final hasIc = shots.containsKey(CardKind.icFront) || shots.containsKey(CardKind.icBack);
    final what = hasPass && hasIc ? 'KYC' : (hasPass ? 'Passport' : 'IC');
    final num = numCtl.text.trim();
    return [if (n.isNotEmpty) n, what, if (hasPass && num.isNotEmpty) num].join(' - ');
  }

  Future<void> _finish(bool combine) async {
    if (shots.isEmpty) return;
    setState(() => working = true);
    final order = [CardKind.passport, CardKind.icFront, CardKind.icBack].where(shots.containsKey).toList();
    if (combine) {
      final title = nameCtl.text.trim().isEmpty
          ? ''
          : '${nameCtl.text.trim()}${numCtl.text.trim().isEmpty ? '' : '  (${numCtl.text.trim()})'}';
      final bytes = await composeKycA4([
        for (final k in order) {'path': shots[k]!, 'kind': k.name}
      ], title: title);
      await AppState.I.addImageBytes(bytes);
    } else {
      for (final k in order) {
        await AppState.I.addImageFile(shots[k]!);
      }
    }
    AppState.I.suggestedName = _suggestName();
    AppState.I.suggestedDocType = shots.containsKey(CardKind.passport) ? 'Passport' : 'IC copy';
    if (mounted) Navigator.pop(context, true);
  }

  Widget _slot(CardKind k) {
    final p = shots[k];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Row(children: [
          Container(
            width: 120,
            height: 120 / k.ratio,
            decoration: BoxDecoration(color: Colors.grey.shade200, borderRadius: BorderRadius.circular(6)),
            clipBehavior: Clip.antiAlias,
            child: p == null ? Icon(k == CardKind.passport ? Icons.menu_book : Icons.badge, color: Colors.grey) : Image.file(File(p), fit: BoxFit.cover),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(k.label, style: const TextStyle(fontWeight: FontWeight.bold)),
              Wrap(spacing: 4, children: [
                TextButton.icon(
                    onPressed: () => _capture(k, 'camera'), icon: const Icon(Icons.crop_free, size: 18), label: const Text('Frame camera')),
                TextButton.icon(
                    onPressed: () => _capture(k, 'auto'), icon: const Icon(Icons.document_scanner, size: 18), label: const Text('Auto edge')),
                TextButton.icon(
                    onPressed: () => _capture(k, 'photo6'),
                    icon: const Icon(Icons.linear_scale, size: 18),
                    label: Text(k == CardKind.passport ? 'Photo + 6 points' : 'Photo + 4 points')),
                TextButton.icon(
                    onPressed: () => _capture(k, 'gallery'), icon: const Icon(Icons.photo_library, size: 18), label: const Text('Gallery')),
                if (p != null)
                  TextButton.icon(
                      onPressed: () => _straighten(k),
                      icon: const Icon(Icons.transform, size: 18),
                      label: const Text('Straighten')),
                if (p != null)
                  TextButton.icon(
                      onPressed: () => setState(() {
                            shots.remove(k);
                            if (k == CardKind.passport) mrz = null;
                          }),
                      icon: const Icon(Icons.close, size: 18),
                      label: const Text('Remove')),
              ]),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _check(bool ok) => Icon(ok ? Icons.verified : Icons.help_outline, color: ok ? Colors.green : Colors.orange, size: 20);

  @override
  Widget build(BuildContext context) {
    final exp = mrz?.expiry;
    final monthsLeft = exp == null ? null : exp.difference(DateTime.now()).inDays / 30.4;
    return Scaffold(
      appBar: AppBar(title: const Text('Passport & IC')),
      body: ListView(padding: const EdgeInsets.all(10), children: [
        _slot(CardKind.passport),
        _slot(CardKind.icFront),
        _slot(CardKind.icBack),
        if (reading) const Padding(padding: EdgeInsets.all(12), child: LinearProgressIndicator()),
        if (shots.containsKey(CardKind.passport) && !reading)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  const Expanded(child: Text('Passport details', style: TextStyle(fontWeight: FontWeight.bold))),
                  TextButton(onPressed: () => _readMrz(shots[CardKind.passport]!), child: const Text('Read again')),
                ]),
                if (mrz != null)
                  const Text('Read from the code lines. Green tick = checked OK. Please compare with the passport.',
                      style: TextStyle(fontSize: 12, color: Colors.black54)),
                TextField(controller: nameCtl, decoration: const InputDecoration(labelText: 'Name')),
                Row(children: [
                  Expanded(child: TextField(controller: numCtl, decoration: const InputDecoration(labelText: 'Passport no.'))),
                  if (mrz != null) _check(mrz!.numberOk),
                  const SizedBox(width: 10),
                  SizedBox(width: 90, child: TextField(controller: natCtl, decoration: const InputDecoration(labelText: 'Nationality'))),
                ]),
                Row(children: [
                  Expanded(child: TextField(controller: dobCtl, decoration: const InputDecoration(labelText: 'Date of birth'))),
                  if (mrz != null) _check(mrz!.birthOk),
                  const SizedBox(width: 10),
                  Expanded(child: TextField(controller: expCtl, decoration: const InputDecoration(labelText: 'Expiry date'))),
                  if (mrz != null) _check(mrz!.expiryOk),
                ]),
                if (mrz != null && mrz!.sex.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text('Sex: ${mrz!.sex}   Issued by: ${mrz!.issuer}')),
                if (monthsLeft != null && monthsLeft < 6)
                  Container(
                    margin: const EdgeInsets.only(top: 8),
                    padding: const EdgeInsets.all(8),
                    color: monthsLeft < 0 ? Colors.red.shade100 : Colors.orange.shade100,
                    child: Text(monthsLeft < 0
                        ? 'This passport has EXPIRED.'
                        : 'This passport expires in less than 6 months (${df.format(exp!)}).'),
                  ),
              ]),
            ),
          ),
        const SizedBox(height: 8),
        if (shots.isNotEmpty) ...[
          FilledButton.icon(
            onPressed: working ? null : () => _finish(true),
            icon: const Icon(Icons.dashboard_customize),
            label: const Text('Combine on one A4 page (actual size)'),
          ),
          const SizedBox(height: 6),
          OutlinedButton.icon(
            onPressed: working ? null : () => _finish(false),
            icon: const Icon(Icons.view_agenda_outlined),
            label: const Text('Add as separate pages'),
          ),
        ] else
          const Padding(
            padding: EdgeInsets.all(12),
            child: Text(
                'Take the passport photo page and/or the IC front and back. Then combine them on one A4 page for KYC, or keep them as separate pages.',
                style: TextStyle(color: Colors.black54)),
          ),
        if (working) const Padding(padding: EdgeInsets.all(12), child: LinearProgressIndicator()),
      ]),
    );
  }
}
