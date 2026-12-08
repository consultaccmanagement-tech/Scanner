import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import 'editor.dart' show askStampSave, penColors;
import 'imaging.dart';
import 'store.dart';

/// List of saved signatures / company chops. With [picking] true, tapping one
/// returns it to the editor.
class StampsScreen extends StatefulWidget {
  const StampsScreen({super.key, this.picking = false});
  final bool picking;
  @override
  State<StampsScreen> createState() => _StampsScreenState();
}

class _StampsScreenState extends State<StampsScreen> {
  List<File> list = [];

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  void _refresh() => setState(() => list = AppState.I.stamps());

  Future<void> _addPicture(ImageSource src) async {
    final x = await ImagePicker().pickImage(source: src, maxWidth: 2400);
    if (x == null || !mounted) return;
    final res = await askStampSave(context);
    if (res == null) return;
    final raw = await File(x.path).readAsBytes();
    final bytes = res.$2 ? await removeWhite(raw) : await toPng(raw);
    await File('${AppState.I.stampsDir.path}/${safeFileName(res.$1)}.png').writeAsBytes(bytes);
    _refresh();
  }

  Future<void> _drawSignature() async {
    final png = await Navigator.push<List<int>>(context, MaterialPageRoute(builder: (_) => const SignaturePad()));
    if (png == null || !mounted) return;
    final res = await askStampSave(context);
    if (res == null) return;
    await File('${AppState.I.stampsDir.path}/${safeFileName(res.$1)}.png').writeAsBytes(png);
    _refresh();
  }

  Future<void> _delete(File f) async {
    final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
              title: const Text('Delete this stamp?'),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete')),
              ],
            ));
    if (ok == true) {
      f.deleteSync();
      _refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.picking ? 'Choose a stamp' : 'Signatures & stamps')),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.all(8),
          child: Wrap(spacing: 8, runSpacing: 8, children: [
            FilledButton.tonalIcon(onPressed: _drawSignature, icon: const Icon(Icons.draw), label: const Text('Draw signature')),
            FilledButton.tonalIcon(
                onPressed: () => _addPicture(ImageSource.camera),
                icon: const Icon(Icons.photo_camera),
                label: const Text('Photo of chop')),
            FilledButton.tonalIcon(
                onPressed: () => _addPicture(ImageSource.gallery),
                icon: const Icon(Icons.photo_library),
                label: const Text('From gallery')),
          ]),
        ),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 12),
          child: Text(
              'Tip: put the company chop on clean white paper and take a photo. "Remove white background" makes the paper see-through.',
              style: TextStyle(fontSize: 12, color: Colors.black54)),
        ),
        Expanded(
          child: list.isEmpty
              ? const Center(child: Text('No stamps yet.'))
              : GridView.builder(
                  padding: const EdgeInsets.all(8),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: 200, childAspectRatio: 1.1, mainAxisSpacing: 8, crossAxisSpacing: 8),
                  itemCount: list.length,
                  itemBuilder: (_, i) {
                    final f = list[i];
                    final name = f.uri.pathSegments.last.replaceAll(RegExp(r'\.\w+$'), '');
                    return Card(
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: widget.picking ? () => Navigator.pop(context, f) : null,
                        onLongPress: () => _delete(f),
                        child: Column(children: [
                          Expanded(
                              child: Container(
                                  color: Colors.white,
                                  padding: const EdgeInsets.all(6),
                                  child: Image.file(f, fit: BoxFit.contain, key: ValueKey(f.statSync().modified)))),
                          Row(children: [
                            Expanded(
                                child: Padding(
                                    padding: const EdgeInsets.only(left: 8),
                                    child: Text(name, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)))),
                            IconButton(
                                visualDensity: VisualDensity.compact,
                                icon: const Icon(Icons.delete_outline, size: 18),
                                onPressed: () => _delete(f)),
                          ]),
                        ]),
                      ),
                    );
                  }),
        ),
      ]),
    );
  }
}

/// Full-screen pad to write a signature with a finger; returns PNG bytes.
class SignaturePad extends StatefulWidget {
  const SignaturePad({super.key});
  @override
  State<SignaturePad> createState() => _SignaturePadState();
}

class _SignaturePadState extends State<SignaturePad> {
  final List<List<Offset>> strokes = [];
  Color color = penColors[1];
  double width = 5;
  Size area = Size.zero;

  Future<void> _done() async {
    if (strokes.isEmpty) return;
    const scale = 3.0;
    final rec = ui.PictureRecorder();
    final c = Canvas(rec);
    c.scale(scale);
    _SigPainter(strokes, color, width).paint(c, area);
    final im = await rec.endRecording().toImage((area.width * scale).round(), (area.height * scale).round());
    final data = await im.toByteData(format: ui.ImageByteFormat.rawRgba);
    // Trim empty space by re-using the white-removal trimmer.
    final png = await rgbaToPng(data!.buffer.asUint8List(), im.width, im.height);
    final trimmed = await removeWhite(png);
    if (mounted) Navigator.pop(context, trimmed);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Sign here'), actions: [
        IconButton(
            onPressed: strokes.isEmpty ? null : () => setState(() => strokes.removeLast()),
            icon: const Icon(Icons.undo)),
        IconButton(onPressed: () => setState(strokes.clear), icon: const Icon(Icons.delete_outline)),
        Padding(
            padding: const EdgeInsets.only(right: 8),
            child: FilledButton(onPressed: _done, child: const Text('Done'))),
      ]),
      body: Column(children: [
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          for (final c in penColors.take(2))
            GestureDetector(
              onTap: () => setState(() => color = c),
              child: Container(
                margin: const EdgeInsets.all(6),
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                    color: c,
                    shape: BoxShape.circle,
                    border: Border.all(color: color == c ? Colors.orange : Colors.white, width: 3)),
              ),
            ),
          const SizedBox(width: 10),
          for (final w in [3.0, 5.0, 8.0])
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: ChoiceChip(
                  label: Text(w == 3 ? 'Thin' : w == 5 ? 'Medium' : 'Thick'),
                  selected: width == w,
                  onSelected: (_) => setState(() => width = w)),
            ),
        ]),
        Expanded(
          child: Container(
            margin: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: Colors.white, border: Border.all(color: Colors.black26)),
            child: LayoutBuilder(builder: (ctx, cons) {
              area = Size(cons.maxWidth, cons.maxHeight);
              return GestureDetector(
                onPanStart: (d) => setState(() => strokes.add([d.localPosition])),
                onPanUpdate: (d) => setState(() => strokes.last.add(d.localPosition)),
                child: CustomPaint(size: area, painter: _SigPainter(strokes, color, width)),
              );
            }),
          ),
        ),
        const Padding(
            padding: EdgeInsets.only(bottom: 16),
            child: Text('Tip: turn the phone sideways for more space.', style: TextStyle(color: Colors.black54))),
      ]),
    );
  }
}

class _SigPainter extends CustomPainter {
  _SigPainter(this.strokes, this.color, this.width);
  final List<List<Offset>> strokes;
  final Color color;
  final double width;
  @override
  void paint(Canvas c, Size size) {
    c.drawRect(Offset.zero & size, Paint()..color = Colors.white);
    final p = Paint()
      ..color = color
      ..strokeWidth = width
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    for (final s in strokes) {
      if (s.length == 1) {
        c.drawCircle(s.first, width / 2, Paint()..color = color);
        continue;
      }
      final path = Path()..moveTo(s.first.dx, s.first.dy);
      for (var i = 1; i < s.length - 1; i++) {
        final m = (s[i] + s[i + 1]) / 2;
        path.quadraticBezierTo(s[i].dx, s[i].dy, m.dx, m.dy);
      }
      path.lineTo(s.last.dx, s.last.dy);
      c.drawPath(path, p);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}
