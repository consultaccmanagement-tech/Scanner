import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'date_stamp.dart';
import 'imaging.dart';
import 'stamps.dart';
import 'store.dart';

// ---------------------------------------------------------------------------
// Drawing operations. Every coordinate is in picture pixels.
// ---------------------------------------------------------------------------

abstract class Op {
  void paint(Canvas c);
}

class LineOp extends Op {
  LineOp(this.a, this.b, this.color, this.width);
  Offset a, b;
  final Color color;
  final double width;
  @override
  void paint(Canvas c) => c.drawLine(
      a,
      b,
      Paint()
        ..color = color
        ..strokeWidth = width
        ..strokeCap = StrokeCap.round);
}

class RectOp extends Op {
  RectOp(this.r, this.color, {this.width = 0, this.fill = false, this.highlight = false});
  Rect r;
  final Color color;
  final double width;
  final bool fill;
  final bool highlight;
  @override
  void paint(Canvas c) {
    final p = Paint()..color = color;
    if (highlight) {
      p.blendMode = BlendMode.multiply;
      p.color = color.withValues(alpha: 0.55);
    } else if (!fill) {
      p
        ..style = PaintingStyle.stroke
        ..strokeWidth = width;
    }
    c.drawRect(r, p);
  }
}

class PathOp extends Op {
  PathOp(this.color, this.width);
  final List<Offset> pts = [];
  final Color color;
  final double width;
  @override
  void paint(Canvas c) {
    final p = Paint()
      ..color = color
      ..strokeWidth = width
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    if (pts.length == 1) {
      c.drawCircle(pts.first, width / 2, p..style = PaintingStyle.fill);
      return;
    }
    // Smooth curve through the points.
    final path = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (var i = 1; i < pts.length - 1; i++) {
      final m = (pts[i] + pts[i + 1]) / 2;
      path.quadraticBezierTo(pts[i].dx, pts[i].dy, m.dx, m.dy);
    }
    path.lineTo(pts.last.dx, pts.last.dy);
    c.drawPath(path, p);
  }
}

class TextOp extends Op {
  TextOp(this.pos, this.text, this.color, this.size, {this.boxWidth});
  final Offset pos;
  final String text;
  final Color color;
  final double size;
  final double? boxWidth;
  @override
  void paint(Canvas c) {
    final tp = TextPainter(
      text: TextSpan(text: text, style: TextStyle(color: color, fontSize: size, height: 1.15)),
      textDirection: ui.TextDirection.ltr,
    )..layout(maxWidth: boxWidth ?? double.infinity);
    tp.paint(c, pos);
  }
}

class ImageOp extends Op {
  ImageOp(this.image, this.rect, {this.opacity = 1});
  final ui.Image image;
  Rect rect;
  final double opacity;
  @override
  void paint(Canvas c) {
    c.drawImageRect(
        image,
        Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
        rect,
        Paint()
          ..filterQuality = FilterQuality.high
          ..color = Color.fromRGBO(0, 0, 0, opacity));
  }
}

class GroupOp extends Op {
  GroupOp(this.ops);
  final List<Op> ops;
  @override
  void paint(Canvas c) {
    for (final o in ops) {
      o.paint(c);
    }
  }
}

enum Tool { zoom, crop, text, replace, line, box, highlight, whiteout, sign, stamp, date, saveStamp }

const toolInfo = {
  Tool.zoom: ('Move / zoom', Icons.pan_tool_alt_outlined),
  Tool.crop: ('Crop', Icons.crop),
  Tool.text: ('Add text', Icons.text_fields),
  Tool.replace: ('Replace text', Icons.find_replace),
  Tool.line: ('Line', Icons.horizontal_rule),
  Tool.box: ('Box', Icons.crop_square),
  Tool.highlight: ('Highlight', Icons.highlight),
  Tool.whiteout: ('Whiteout', Icons.format_color_reset),
  Tool.sign: ('Sign', Icons.draw),
  Tool.stamp: ('Stamp', Icons.approval),
  Tool.date: ('Date stamp', Icons.event_available),
  Tool.saveStamp: ('Save as stamp', Icons.bookmark_add_outlined),
};

const toolHelp = {
  Tool.zoom: 'Pinch to zoom, drag to move. Zoom in before signing small boxes.',
  Tool.crop: 'Drag a box around the part to keep.',
  Tool.text: 'Tap where the text should start.',
  Tool.replace: 'Drag a box over the old words, then type the new words.',
  Tool.line: 'Drag to draw a straight line.',
  Tool.box: 'Drag to draw a box.',
  Tool.highlight: 'Drag over the words to highlight.',
  Tool.whiteout: 'Drag over the part to cover in white.',
  Tool.sign: 'Write your signature with your finger. Lift and continue as needed.',
  Tool.stamp: 'Tap to place the stamp, or drag a box for its size.',
  Tool.date: 'Tap where the date stamp should go.',
  Tool.saveStamp: 'Drag a box around a signature or chop to keep it as a stamp.',
};

const penColors = [Color(0xFF111111), Color(0xFF1F3FB0), Color(0xFFC0201F), Color(0xFF1B7F3A)];

class _Snap {
  _Snap(this.base, this.ops);
  final ui.Image base;
  final List<Op> ops;
}

class EditorScreen extends StatefulWidget {
  const EditorScreen({super.key, required this.page});
  final ScanPage page;
  @override
  State<EditorScreen> createState() => _EditorScreenState();
}

class _EditorScreenState extends State<EditorScreen> {
  ui.Image? base;
  List<Op> ops = [];
  final List<_Snap> undo = [];
  Tool tool = Tool.zoom;
  Color color = penColors[0];
  int thick = 1; // 0 thin, 1 medium, 2 thick
  int textSize = 1;
  Offset? dragA, dragB;
  PathOp? curPath;
  File? stampFile;
  ui.Image? stampImage;
  DateStampSpec dateSpec = DateStampSpec();
  ui.Image? dateImage;
  bool dirty = false;
  bool busy = false;
  final tc = TransformationController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final bytes = await File(widget.page.path).readAsBytes();
    final codec = await ui.instantiateImageCodec(bytes);
    final f = await codec.getNextFrame();
    setState(() => base = f.image);
    final last = AppState.I.prefs.getString('lastStamp');
    if (last != null && File(last).existsSync()) await _setStamp(File(last));
  }

  double get _w => base!.width.toDouble();
  double get strokeW => _w * [0.0025, 0.0045, 0.008][thick];
  double get fontSize => _w * [0.022, 0.032, 0.046][textSize];

  void _push() {
    undo.add(_Snap(base!, List.of(ops)));
    if (undo.length > 30) undo.removeAt(0);
    dirty = true;
  }

  void _undo() {
    if (undo.isEmpty) return;
    final s = undo.removeLast();
    setState(() {
      base = s.base;
      ops = s.ops;
    });
  }

  Future<ui.Image> _flatten({Rect? crop}) async {
    final w = base!.width, h = base!.height;
    final r = crop ?? Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble());
    final rec = ui.PictureRecorder();
    final c = Canvas(rec);
    c.translate(-r.left, -r.top);
    c.drawImage(base!, Offset.zero, Paint()..filterQuality = FilterQuality.high);
    for (final o in ops) {
      o.paint(c);
    }
    return rec.endRecording().toImage(r.width.round(), r.height.round());
  }

  Rect _clampRect(Rect r) =>
      r.intersect(Rect.fromLTWH(0, 0, _w, base!.height.toDouble()));

  Future<void> _setStamp(File f) async {
    final codec = await ui.instantiateImageCodec(await f.readAsBytes());
    final fr = await codec.getNextFrame();
    setState(() {
      stampFile = f;
      stampImage = fr.image;
    });
    AppState.I.prefs.setString('lastStamp', f.path);
  }

  Future<String?> _askText(String title, {String hint = ''}) {
    final ctl = TextEditingController();
    return showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
              title: Text(title),
              content: TextField(
                  controller: ctl,
                  autofocus: true,
                  maxLines: null,
                  decoration: InputDecoration(hintText: hint)),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
                FilledButton(onPressed: () => Navigator.pop(ctx, ctl.text), child: const Text('OK')),
              ],
            ));
  }

  // ----- gestures (positions already in picture pixels) -----

  void _start(Offset p) {
    setState(() {
      if (tool == Tool.sign) {
        curPath = PathOp(color, strokeW * 0.9)..pts.add(p);
      } else {
        dragA = p;
        dragB = p;
      }
    });
  }

  void _move(Offset p) {
    setState(() {
      if (curPath != null) {
        curPath!.pts.add(p);
      } else if (dragA != null) {
        dragB = p;
      }
    });
  }

  Future<void> _end() async {
    if (curPath != null) {
      _push();
      setState(() {
        ops.add(curPath!);
        curPath = null;
      });
      return;
    }
    final a = dragA, b = dragB;
    setState(() {
      dragA = null;
      dragB = null;
    });
    if (a == null || b == null) return;
    final r = _clampRect(Rect.fromPoints(a, b));
    final isTap = (a - b).distance < _w * 0.015;
    switch (tool) {
      case Tool.line:
        if (isTap) return;
        _push();
        setState(() => ops.add(LineOp(a, b, color, strokeW)));
      case Tool.box:
        if (isTap) return;
        _push();
        setState(() => ops.add(RectOp(r, color, width: strokeW)));
      case Tool.highlight:
        if (isTap) return;
        _push();
        setState(() => ops.add(RectOp(r, const Color(0xFFFFE94D), highlight: true)));
      case Tool.whiteout:
        if (isTap) return;
        _push();
        setState(() => ops.add(RectOp(r, Colors.white, fill: true)));
      case Tool.text:
        final t = await _askText('Add text');
        if (t == null || t.trim().isEmpty) return;
        _push();
        setState(() => ops.add(TextOp(a, t, color, fontSize)));
      case Tool.replace:
        if (isTap) return;
        final t = await _askText('New words', hint: 'Type the replacement text');
        if (t == null) return;
        _push();
        final lines = '\n'.allMatches(t).length + 1;
        final fs = r.height / lines * 0.78;
        setState(() => ops.add(GroupOp([
              RectOp(r, Colors.white, fill: true),
              TextOp(Offset(r.left + 2, r.top + r.height * 0.04), t, color, fs, boxWidth: null),
            ])));
      case Tool.crop:
        if (isTap || r.width < 20 || r.height < 20) return;
        setState(() => busy = true);
        final im = await _flatten(crop: r);
        _push();
        setState(() {
          base = im;
          ops = [];
          busy = false;
        });
      case Tool.stamp:
        if (stampImage == null) {
          _pickStamp();
          return;
        }
        final im = stampImage!;
        final ar = im.height / im.width;
        Rect place;
        if (isTap) {
          final w = _w * 0.25;
          place = Rect.fromCenter(center: a, width: w, height: w * ar);
        } else {
          // Keep the stamp's shape inside the dragged box.
          final w = math.min(r.width, r.height / ar);
          place = Rect.fromLTWH(r.left, r.top, w, w * ar);
        }
        _push();
        setState(() => ops.add(ImageOp(im, place)));
      case Tool.date:
        dateImage ??= await renderDateStamp(dateSpec);
        final im = dateImage!;
        final w = _w * stampWidthShare(dateSpec.size);
        final h = w * im.height / im.width;
        // Real stamps are rarely perfectly straight: tiny tilt.
        _push();
        setState(() => ops.add(_TiltedImageOp(im, Rect.fromCenter(center: a, width: w, height: h), -0.03)));
      case Tool.saveStamp:
        if (isTap || r.width < 10) return;
        await _saveAsStamp(r);
      default:
        break;
    }
  }

  Future<void> _saveAsStamp(Rect r) async {
    setState(() => busy = true);
    final im = await _flatten(crop: r);
    final data = await im.toByteData(format: ui.ImageByteFormat.rawRgba);
    final png = await rgbaToPng(data!.buffer.asUint8List(), im.width, im.height);
    if (!mounted) return;
    setState(() => busy = false);
    final res = await askStampSave(context);
    if (res == null) return;
    final bytes = res.$2 ? await removeWhite(png) : png;
    final f = File('${AppState.I.stampsDir.path}/${safeFileName(res.$1)}.png');
    await f.writeAsBytes(bytes);
    await _setStamp(f);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Saved stamp "${res.$1}"')));
    }
  }

  Future<void> _pickStamp() async {
    final f = await Navigator.push<File>(context, MaterialPageRoute(builder: (_) => const StampsScreen(picking: true)));
    if (f != null) {
      await _setStamp(f);
      setState(() => tool = Tool.stamp);
    }
  }

  Future<void> _chooseTool(Tool t) async {
    if (t == Tool.date) {
      final s = await showDateStampDialog(context, dateSpec);
      if (s == null) return;
      dateSpec = s;
      dateImage = await renderDateStamp(dateSpec);
    }
    if (t == Tool.stamp && stampImage == null) {
      await _pickStamp();
      if (stampImage == null) return;
    }
    setState(() => tool = t);
    if (mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(toolHelp[t]!), duration: const Duration(seconds: 2)));
    }
  }

  Future<void> _save() async {
    setState(() => busy = true);
    final im = await _flatten();
    final data = await im.toByteData(format: ui.ImageByteFormat.rawRgba);
    final jpg = await rgbaToJpg(data!.buffer.asUint8List(), im.width, im.height);
    final path = AppState.I.newWorkPath('jpg');
    await File(path).writeAsBytes(jpg);
    widget.page.path = path;
    widget.page.ocrText = null;
    AppState.I.changed();
    if (mounted) Navigator.pop(context, true);
  }

  Future<bool> _confirmLeave() async {
    if (!dirty) return true;
    final r = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
              title: const Text('Leave without saving?'),
              content: const Text('Your changes on this page will be lost.'),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Stay')),
                TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Discard changes')),
              ],
            ));
    return r ?? false;
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await _confirmLeave() && context.mounted) Navigator.pop(context);
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Edit page'),
          actions: [
            IconButton(tooltip: 'Undo', onPressed: undo.isEmpty ? null : _undo, icon: const Icon(Icons.undo)),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: FilledButton.icon(
                  onPressed: base == null || busy ? null : _save, icon: const Icon(Icons.check), label: const Text('Save')),
            ),
          ],
        ),
        body: base == null
            ? const Center(child: CircularProgressIndicator())
            : Column(children: [
                Expanded(child: _canvas()),
                _optionsBar(),
                _toolBar(),
              ]),
      ),
    );
  }

  Widget _canvas() {
    return Container(
      color: Colors.grey.shade300,
      child: LayoutBuilder(builder: (ctx, cons) {
        final s = math.min(cons.maxWidth / _w, cons.maxHeight / base!.height);
        final size = Size(_w * s, base!.height * s);
        Offset toImg(Offset local) => local / s;
        final drawing = tool != Tool.zoom;
        return Stack(children: [
          InteractiveViewer(
            transformationController: tc,
            panEnabled: !drawing,
            scaleEnabled: !drawing,
            minScale: 1,
            maxScale: 8,
            boundaryMargin: const EdgeInsets.all(80),
            child: Center(
              child: SizedBox.fromSize(
                size: size,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onPanStart: drawing ? (d) => _start(toImg(d.localPosition)) : null,
                  onPanUpdate: drawing ? (d) => _move(toImg(d.localPosition)) : null,
                  onPanEnd: drawing ? (_) => _end() : null,
                  onTapUp: drawing && tool != Tool.sign
                      ? (d) {
                          final p = toImg(d.localPosition);
                          dragA = p;
                          dragB = p;
                          _end();
                        }
                      : null,
                  child: CustomPaint(
                    size: size,
                    painter: _PagePainter(this, s),
                  ),
                ),
              ),
            ),
          ),
          if (busy) const Center(child: CircularProgressIndicator()),
        ]);
      }),
    );
  }

  Widget _optionsBar() {
    final showColor = {Tool.text, Tool.replace, Tool.line, Tool.box, Tool.sign}.contains(tool);
    final showThick = {Tool.line, Tool.box, Tool.sign}.contains(tool);
    final showSize = tool == Tool.text;
    if (tool == Tool.stamp) {
      return Container(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Row(children: [
          if (stampFile != null)
            Container(
              height: 40,
              width: 70,
              color: Colors.white,
              child: Image.file(stampFile!, fit: BoxFit.contain),
            ),
          const SizedBox(width: 8),
          Expanded(
              child: Text(stampFile == null ? 'No stamp chosen' : stampFile!.uri.pathSegments.last.replaceAll(RegExp(r'\.\w+$'), ''),
                  overflow: TextOverflow.ellipsis)),
          TextButton.icon(onPressed: _pickStamp, icon: const Icon(Icons.swap_horiz), label: const Text('Choose stamp')),
        ]),
      );
    }
    if (!showColor && !showThick && !showSize) {
      return Container(
        width: double.infinity,
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        padding: const EdgeInsets.all(10),
        child: Text(toolHelp[tool]!, style: const TextStyle(fontSize: 13)),
      );
    }
    return Container(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: [
          if (showColor)
            for (final c in penColors)
              GestureDetector(
                onTap: () => setState(() => color = c),
                child: Container(
                  margin: const EdgeInsets.all(4),
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                      color: c,
                      shape: BoxShape.circle,
                      border: Border.all(color: color == c ? Colors.orange : Colors.white, width: 3)),
                ),
              ),
          if (showThick) ...[
            const SizedBox(width: 10),
            for (var i = 0; i < 3; i++)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: ChoiceChip(
                    label: Text(['Thin', 'Medium', 'Thick'][i]),
                    selected: thick == i,
                    onSelected: (_) => setState(() => thick = i)),
              ),
          ],
          if (showSize) ...[
            const SizedBox(width: 10),
            for (var i = 0; i < 3; i++)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: ChoiceChip(
                    label: Text(['Small', 'Medium', 'Large'][i]),
                    selected: textSize == i,
                    onSelected: (_) => setState(() => textSize = i)),
              ),
          ],
        ]),
      ),
    );
  }

  Widget _toolBar() {
    return SafeArea(
      top: false,
      child: SizedBox(
        height: 72,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 4),
          children: [
            for (final t in Tool.values)
              InkWell(
                onTap: () => _chooseTool(t),
                child: Container(
                  width: 74,
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  decoration: BoxDecoration(
                    color: tool == t ? Theme.of(context).colorScheme.primaryContainer : null,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                    Icon(toolInfo[t]!.$2),
                    const SizedBox(height: 4),
                    Text(toolInfo[t]!.$1, style: const TextStyle(fontSize: 11), textAlign: TextAlign.center, maxLines: 2),
                  ]),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _TiltedImageOp extends ImageOp {
  _TiltedImageOp(super.image, super.rect, this.angle) : super(opacity: 0.92);
  final double angle;
  @override
  void paint(Canvas c) {
    c.save();
    c.translate(rect.center.dx, rect.center.dy);
    c.rotate(angle);
    c.translate(-rect.center.dx, -rect.center.dy);
    super.paint(c);
    c.restore();
  }
}

class _PagePainter extends CustomPainter {
  _PagePainter(this.st, this.scale);
  final _EditorScreenState st;
  final double scale;
  @override
  void paint(Canvas c, Size size) {
    c.save();
    c.scale(scale);
    c.drawImage(st.base!, Offset.zero, Paint()..filterQuality = FilterQuality.medium);
    for (final o in st.ops) {
      o.paint(c);
    }
    st.curPath?.paint(c);
    final a = st.dragA, b = st.dragB;
    if (a != null && b != null && a != b) {
      final r = Rect.fromPoints(a, b);
      final p = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2 / scale
        ..color = Colors.orange;
      switch (st.tool) {
        case Tool.line:
          LineOp(a, b, st.color, st.strokeW).paint(c);
        case Tool.highlight:
          RectOp(r, const Color(0xFFFFE94D), highlight: true).paint(c);
        case Tool.whiteout:
          RectOp(r, Colors.white, fill: true).paint(c);
          c.drawRect(r, p);
        case Tool.box:
          RectOp(r, st.color, width: st.strokeW).paint(c);
        case Tool.crop:
          final dim = Paint()..color = Colors.black45;
          final full = Path()..addRect(Rect.fromLTWH(0, 0, st._w, st.base!.height.toDouble()));
          final hole = Path()..addRect(r);
          c.drawPath(Path.combine(PathOperation.difference, full, hole), dim);
          c.drawRect(r, p);
        default:
          c.drawRect(r, p);
      }
    }
    c.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}

/// Asks for a stamp name and whether to remove the white background.
Future<(String, bool)?> askStampSave(BuildContext context) {
  final ctl = TextEditingController(text: 'Stamp ${DateTime.now().millisecondsSinceEpoch % 100000}');
  var remove = true;
  return showDialog<(String, bool)>(
      context: context,
      builder: (ctx) => StatefulBuilder(
            builder: (ctx, setS) => AlertDialog(
              title: const Text('Save as stamp'),
              content: Column(mainAxisSize: MainAxisSize.min, children: [
                TextField(controller: ctl, decoration: const InputDecoration(labelText: 'Name (e.g. My signature, ABC chop)')),
                SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Remove white background'),
                    value: remove,
                    onChanged: (v) => setS(() => remove = v)),
              ]),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
                FilledButton(onPressed: () => Navigator.pop(ctx, (ctl.text, remove)), child: const Text('Save')),
              ],
            ),
          ));
}

/// Unused helper kept for clarity: bytes of a ui.Image as PNG.
Future<Uint8List> imageToPng(ui.Image im) async =>
    (await im.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
