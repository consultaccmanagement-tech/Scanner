import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;

import 'store.dart';

// ---------------------------------------------------------------------------
// Perspective straightening. Points are fractions (0..1) of the picture.
// 4 points: TL, TR, BR, BL.
// 6 points: TL, TR, fold-right, BR, BL, fold-left. The top half
// (TL, TR, foldR, foldL) and the bottom half (foldL, foldR, BR, BL) are
// flattened separately, then joined: good for a passport bent at the fold.
// ---------------------------------------------------------------------------

/// Maps unit square (u,v) to the quad p0(0,0) p1(1,0) p2(1,1) p3(0,1).
class _SquareToQuad {
  _SquareToQuad(List<double> q) {
    final x0 = q[0], y0 = q[1], x1 = q[2], y1 = q[3], x2 = q[4], y2 = q[5], x3 = q[6], y3 = q[7];
    final dx1 = x1 - x2, dx2 = x3 - x2, dx3 = x0 - x1 + x2 - x3;
    final dy1 = y1 - y2, dy2 = y3 - y2, dy3 = y0 - y1 + y2 - y3;
    if (dx3.abs() < 1e-9 && dy3.abs() < 1e-9) {
      a = x1 - x0;
      b = x2 - x1;
      c = x0;
      d = y1 - y0;
      e = y2 - y1;
      f = y0;
      g = 0;
      h = 0;
    } else {
      final den = dx1 * dy2 - dx2 * dy1;
      g = (dx3 * dy2 - dx2 * dy3) / den;
      h = (dx1 * dy3 - dx3 * dy1) / den;
      a = x1 - x0 + g * x1;
      b = x3 - x0 + h * x3;
      c = x0;
      d = y1 - y0 + g * y1;
      e = y3 - y0 + h * y3;
      f = y0;
    }
  }
  late double a, b, c, d, e, f, g, h;
  (double, double) map(double u, double v) {
    final w = g * u + h * v + 1;
    return ((a * u + b * v + c) / w, (d * u + e * v + f) / w);
  }
}

void _warpInto(img.Image src, List<double> quadPx, img.Image dst, int dy, int w, int hgt) {
  final m = _SquareToQuad(quadPx);
  for (var y = 0; y < hgt; y++) {
    final v = (y + 0.5) / hgt;
    for (var x = 0; x < w; x++) {
      final (sx, sy) = m.map((x + 0.5) / w, v);
      final p = src.getPixelInterpolate(sx, sy, interpolation: img.Interpolation.linear);
      dst.setPixelRgb(x, y + dy, p.r, p.g, p.b);
    }
  }
}

double _dist(List<double> p, int i, int j) => math.sqrt(math.pow(p[i * 2] - p[j * 2], 2) + math.pow(p[i * 2 + 1] - p[j * 2 + 1], 2));

Uint8List _warpJob(Map<String, Object> a) {
  var src = img.decodeImage(File(a['src'] as String).readAsBytesSync())!;
  src = img.bakeOrientation(src);
  final pts = (a['pts'] as List).cast<double>();
  final px = <double>[];
  for (var i = 0; i < pts.length; i += 2) {
    px
      ..add(pts[i] * src.width)
      ..add(pts[i + 1] * src.height);
  }
  final passport = a['passport'] as bool;
  if (px.length == 8) {
    // TL TR BR BL
    final wPx = (_dist(px, 0, 1) + _dist(px, 3, 2)) / 2;
    final hPx = (_dist(px, 0, 3) + _dist(px, 1, 2)) / 2;
    final scale = math.min(1.0, 2400 / math.max(wPx, hPx));
    final w = math.max(10, (wPx * scale).round()), h = math.max(10, (hPx * scale).round());
    final out = img.Image(width: w, height: h);
    _warpInto(src, px, out, 0, w, h);
    return img.encodeJpg(out, quality: 92);
  }
  // 6 points: 0 TL, 1 TR, 2 foldR, 3 BR, 4 BL, 5 foldL
  final top = [px[0], px[1], px[2], px[3], px[4], px[5], px[10], px[11]];
  final bottom = [px[10], px[11], px[4], px[5], px[6], px[7], px[8], px[9]];
  final wPx = (_dist(px, 0, 1) + _dist(px, 5, 2) + _dist(px, 4, 3)) / 3;
  final hTopPx = (_dist(px, 0, 5) + _dist(px, 1, 2)) / 2;
  final hBotPx = (_dist(px, 5, 4) + _dist(px, 2, 3)) / 2;
  final scale = math.min(1.0, 2000 / wPx);
  final w = math.max(10, (wPx * scale).round());
  int hTop, hBot;
  if (passport) {
    // Each passport page is 125 x 88 mm.
    hTop = (w * 88 / 125).round();
    hBot = hTop;
  } else {
    hTop = math.max(10, (hTopPx * scale).round());
    hBot = math.max(10, (hBotPx * scale).round());
  }
  final out = img.Image(width: w, height: hTop + hBot);
  _warpInto(src, top, out, 0, w, hTop);
  _warpInto(src, bottom, out, hTop, w, hBot);
  return img.encodeJpg(out, quality: 92);
}

/// Straightens [path] using 4 or 6 points (fractions). Returns JPEG bytes.
Future<Uint8List> warpFile(String path, List<double> pts, {bool passport = false}) =>
    compute(_warpJob, {'src': path, 'pts': pts, 'passport': passport});

// ---------------------------------------------------------------------------
// Screen: drag the points onto the corners (and the fold).
// ---------------------------------------------------------------------------

class StraightenScreen extends StatefulWidget {
  const StraightenScreen({super.key, required this.path, this.sixPoints = true, this.passport = false});
  final String path;
  final bool sixPoints;
  final bool passport;
  @override
  State<StraightenScreen> createState() => _StraightenScreenState();
}

class _StraightenScreenState extends State<StraightenScreen> {
  ui.Image? image;
  late bool six = widget.sixPoints;
  late bool passport = widget.passport;
  // Fractions of the picture. Order for 6: TL, TR, foldR, BR, BL, foldL.
  List<Offset> pts = [];
  int? drag;
  Offset? dragPos;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final codec = await ui.instantiateImageCodec(await File(widget.path).readAsBytes());
    final fr = await codec.getNextFrame();
    setState(() {
      image = fr.image;
      _reset();
    });
  }

  void _reset() {
    const l = 0.12, r = 0.88, t = 0.1, b = 0.9;
    pts = six
        ? const [Offset(l, t), Offset(r, t), Offset(r, 0.5), Offset(r, b), Offset(l, b), Offset(l, 0.5)]
        : const [Offset(l, t), Offset(r, t), Offset(r, b), Offset(l, b)];
  }

  void _toggle(bool v) {
    setState(() {
      if (v == six) return;
      if (v) {
        // Insert fold points half-way down each side.
        pts = [pts[0], pts[1], (pts[1] + pts[2]) / 2, pts[2], pts[3], (pts[0] + pts[3]) / 2];
      } else {
        pts = [pts[0], pts[1], pts[3], pts[4]];
      }
      six = v;
    });
  }

  Future<void> _done() async {
    setState(() => busy = true);
    final flat = <double>[for (final p in pts) ...[p.dx, p.dy]];
    final bytes = await warpFile(widget.path, flat, passport: six && passport);
    final out = AppState.I.newWorkPath('jpg');
    await File(out).writeAsBytes(bytes);
    if (mounted) Navigator.pop(context, out);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: const Text('Straighten'),
        actions: [
          IconButton(tooltip: 'Reset points', onPressed: () => setState(_reset), icon: const Icon(Icons.restart_alt)),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: FilledButton.icon(
                onPressed: image == null || busy ? null : _done, icon: const Icon(Icons.check), label: const Text('Done')),
          ),
        ],
      ),
      body: image == null
          ? const Center(child: CircularProgressIndicator())
          : Column(children: [
              Container(
                color: Colors.grey.shade900,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: Column(children: [
                  SegmentedButton<bool>(
                    style: SegmentedButton.styleFrom(foregroundColor: Colors.white, selectedForegroundColor: Colors.black),
                    segments: const [
                      ButtonSegment(value: false, label: Text('4 points (flat page)')),
                      ButtonSegment(value: true, label: Text('6 points (bent at fold)')),
                    ],
                    selected: {six},
                    onSelectionChanged: (s) => _toggle(s.first),
                  ),
                  if (six)
                    Row(children: [
                      Checkbox(value: passport, onChanged: (v) => setState(() => passport = v ?? false)),
                      const Expanded(
                          child: Text('Passport (make both halves the exact passport page shape)',
                              style: TextStyle(color: Colors.white, fontSize: 12))),
                    ]),
                  Text(
                      six
                          ? 'Drag the 4 green dots to the outer corners and the 2 orange dots to the ends of the fold (the middle crease).'
                          : 'Drag the 4 dots to the corners of the page.',
                      style: const TextStyle(color: Colors.white70, fontSize: 12),
                      textAlign: TextAlign.center),
                ]),
              ),
              Expanded(
                child: LayoutBuilder(builder: (ctx, cons) {
                  final im = image!;
                  const pad = 24.0;
                  final s = math.min((cons.maxWidth - 2 * pad) / im.width, (cons.maxHeight - 2 * pad) / im.height);
                  final size = Size(im.width * s, im.height * s);
                  final origin = Offset((cons.maxWidth - size.width) / 2, (cons.maxHeight - size.height) / 2);
                  Offset toScreen(Offset f) => origin + Offset(f.dx * size.width, f.dy * size.height);
                  Offset toFrac(Offset p) => Offset(((p.dx - origin.dx) / size.width).clamp(0.0, 1.0),
                      ((p.dy - origin.dy) / size.height).clamp(0.0, 1.0));
                  return GestureDetector(
                    onPanStart: (d) {
                      var best = -1;
                      var bd = 60.0;
                      for (var i = 0; i < pts.length; i++) {
                        final dd = (toScreen(pts[i]) - d.localPosition).distance;
                        if (dd < bd) {
                          bd = dd;
                          best = i;
                        }
                      }
                      if (best >= 0) {
                        setState(() {
                          drag = best;
                          dragPos = d.localPosition;
                        });
                      }
                    },
                    onPanUpdate: (d) {
                      if (drag == null) return;
                      setState(() {
                        pts[drag!] = toFrac(toScreen(pts[drag!]) + d.delta);
                        dragPos = toScreen(pts[drag!]);
                      });
                    },
                    onPanEnd: (_) => setState(() {
                      drag = null;
                      dragPos = null;
                    }),
                    child: CustomPaint(
                      size: Size(cons.maxWidth, cons.maxHeight),
                      painter: _PointsPainter(im, origin, size, [for (final p in pts) toScreen(p)], six, drag, busy),
                    ),
                  );
                }),
              ),
            ]),
    );
  }
}

class _PointsPainter extends CustomPainter {
  _PointsPainter(this.im, this.origin, this.size, this.pts, this.six, this.drag, this.busy);
  final ui.Image im;
  final Offset origin;
  final Size size;
  final List<Offset> pts;
  final bool six;
  final int? drag;
  final bool busy;

  @override
  void paint(Canvas c, Size area) {
    final dst = origin & size;
    c.drawImageRect(im, Rect.fromLTWH(0, 0, im.width.toDouble(), im.height.toDouble()), dst,
        Paint()..filterQuality = FilterQuality.medium);
    final line = Paint()
      ..color = Colors.greenAccent
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    final outline = Path()..addPolygon(pts, true);
    c.drawPath(outline, line);
    if (six) {
      c.drawLine(pts[5], pts[2], line..color = Colors.orangeAccent);
    }
    for (var i = 0; i < pts.length; i++) {
      final fold = six && (i == 2 || i == 5);
      final col = fold ? Colors.orangeAccent : Colors.greenAccent;
      c.drawCircle(pts[i], drag == i ? 16 : 12, Paint()..color = col.withValues(alpha: 0.35));
      c.drawCircle(pts[i], drag == i ? 16 : 12, Paint()
        ..color = col
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3);
    }
    // Magnifier while dragging so the point can be placed exactly.
    if (drag != null) {
      final p = pts[drag!];
      const r = 55.0, zoom = 3.0;
      final center = Offset(p.dx < area.width / 2 ? area.width - r - 10 : r + 10, r + 10);
      final fx = (p.dx - origin.dx) / size.width * im.width;
      final fy = (p.dy - origin.dy) / size.height * im.height;
      final srcHalf = r / zoom * im.width / size.width;
      c.save();
      c.clipPath(Path()..addOval(Rect.fromCircle(center: center, radius: r)));
      c.drawImageRect(im, Rect.fromCenter(center: Offset(fx, fy), width: srcHalf * 2, height: srcHalf * 2),
          Rect.fromCircle(center: center, radius: r), Paint());
      c.restore();
      c.drawCircle(center, r, Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2);
      c.drawLine(center - const Offset(10, 0), center + const Offset(10, 0), Paint()..color = Colors.red..strokeWidth = 1.5);
      c.drawLine(center - const Offset(0, 10), center + const Offset(0, 10), Paint()..color = Colors.red..strokeWidth = 1.5);
    }
    if (busy) {
      c.drawRect(Offset.zero & area, Paint()..color = Colors.black45);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}
