import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

/// Image processing helpers. Heavy work runs in a background isolate via
/// [compute] so the screen never freezes.

const filterNames = ['Original', 'Magic colour', 'Grayscale', 'B&W', 'Lighten'];

img.Image _load(String path) {
  final im = img.decodeImage(File(path).readAsBytesSync());
  if (im == null) throw Exception('Cannot read picture');
  return img.bakeOrientation(im);
}

img.Image _limit(img.Image im, int maxSide) {
  final m = math.max(im.width, im.height);
  if (m <= maxSide) return im;
  final s = maxSide / m;
  return img.copyResize(im,
      width: (im.width * s).round(), height: (im.height * s).round(), interpolation: img.Interpolation.average);
}

/// Blurred, low-resolution copy scaled back up: the "paper background".
img.Image _background(img.Image src) {
  final small = img.copyResize(src,
      width: math.max(8, src.width ~/ 24), height: math.max(8, src.height ~/ 24), interpolation: img.Interpolation.average);
  // Max filter first so dark text does not darken the paper estimate.
  final dil = small.clone();
  for (var y = 0; y < small.height; y++) {
    for (var x = 0; x < small.width; x++) {
      num r = 0, g = 0, b = 0;
      for (var dy = -1; dy <= 1; dy++) {
        for (var dx = -1; dx <= 1; dx++) {
          final p = small.getPixelClamped(x + dx, y + dy);
          r = math.max(r, p.r);
          g = math.max(g, p.g);
          b = math.max(b, p.b);
        }
      }
      dil.setPixelRgb(x, y, r, g, b);
    }
  }
  final bl = img.gaussianBlur(dil, radius: 2);
  return img.copyResize(bl, width: src.width, height: src.height, interpolation: img.Interpolation.linear);
}

img.Image applyFilterImage(img.Image src, String filter) {
  switch (filter) {
    case 'Grayscale':
      return img.grayscale(src.clone());
    case 'Lighten':
      return img.adjustColor(src.clone(), brightness: 1.12, contrast: 1.1, gamma: 0.9);
    case 'Magic colour':
    case 'B&W':
      final bg = _background(src);
      final out = img.Image(width: src.width, height: src.height);
      final bw = filter == 'B&W';
      for (var y = 0; y < src.height; y++) {
        for (var x = 0; x < src.width; x++) {
          final p = src.getPixel(x, y);
          final q = bg.getPixel(x, y);
          double n(num c, num b) => (c / math.max(40, b) * 255).clamp(0, 255).toDouble();
          var r = n(p.r, q.r), g = n(p.g, q.g), b = n(p.b, q.b);
          if (bw) {
            final l = 0.299 * r + 0.587 * g + 0.114 * b;
            final v = l < 175 ? 0 : (l < 205 ? ((l - 175) / 30 * 255) : 255);
            out.setPixelRgb(x, y, v, v, v);
          } else {
            // Stretch contrast and push near-white paper to pure white.
            double s(double c) {
              final t = ((c - 60) / (235 - 60)).clamp(0.0, 1.0);
              return 255 * math.pow(t, 1.25).toDouble();
            }
            r = s(r);
            g = s(g);
            b = s(b);
            // Boost colour saturation a little (stamps, signatures).
            final l = (r + g + b) / 3;
            r = (l + (r - l) * 1.35).clamp(0, 255);
            g = (l + (g - l) * 1.35).clamp(0, 255);
            b = (l + (b - l) * 1.35).clamp(0, 255);
            out.setPixelRgb(x, y, r, g, b);
          }
        }
      }
      return out;
    default:
      return src;
  }
}

Uint8List _filterJob(Map<String, Object> a) {
  var im = _load(a['src'] as String);
  im = _limit(im, a['max'] as int);
  im = applyFilterImage(im, a['filter'] as String);
  return img.encodeJpg(im, quality: 88);
}

/// Returns JPEG bytes of [srcPath] with [filter] applied, at most [maxSide] px.
Future<Uint8List> filterFile(String srcPath, String filter, {int maxSide = 2400}) =>
    compute(_filterJob, {'src': srcPath, 'filter': filter, 'max': maxSide});

Uint8List _rotateJob(Map<String, Object> a) {
  final im = _load(a['src'] as String);
  return img.encodeJpg(img.copyRotate(im, angle: a['deg'] as int), quality: 90);
}

Future<Uint8List> rotateFile(String path, int degrees) => compute(_rotateJob, {'src': path, 'deg': degrees});

Uint8List _normalizeJob(Map<String, Object> a) {
  final im = _limit(_load(a['src'] as String), a['max'] as int);
  return img.encodeJpg(im, quality: 90);
}

/// Fixes orientation and limits size of a photo from the camera / gallery.
Future<Uint8List> normalizeFile(String path, {int maxSide = 2600}) =>
    compute(_normalizeJob, {'src': path, 'max': maxSide});

/// Crop by fractions (0..1) of the picture; used by the frame-guide camera.
Uint8List _cropFracJob(Map<String, Object> a) {
  final im = _load(a['src'] as String);
  final l = a['l'] as double, t = a['t'] as double, w = a['w'] as double, h = a['h'] as double;
  var x = (l * im.width).round().clamp(0, im.width - 2);
  var y = (t * im.height).round().clamp(0, im.height - 2);
  var cw = (w * im.width).round().clamp(1, im.width - x);
  var ch = (h * im.height).round().clamp(1, im.height - y);
  var out = img.copyCrop(im, x: x, y: y, width: cw, height: ch);
  out = _limit(out, 2000);
  return img.encodeJpg(out, quality: 92);
}

Future<Uint8List> cropFraction(String path, double l, double t, double w, double h) =>
    compute(_cropFracJob, {'src': path, 'l': l, 't': t, 'w': w, 'h': h});

/// Fraction of the picture that is blown-out glare (very bright, colourless).
double _glareJob(String path) {
  final im = _limit(_load(path), 300);
  var n = 0;
  for (final p in im) {
    final mx = math.max(p.r, math.max(p.g, p.b));
    final mn = math.min(p.r, math.min(p.g, p.b));
    if (mn > 245 && mx - mn < 12) n++;
  }
  return n / (im.width * im.height);
}

Future<double> glareFraction(String path) => compute(_glareJob, path);

/// Makes white / near-white pixels see-through (for signature and chop images).
Uint8List _removeWhiteJob(Uint8List bytes) {
  var im = img.decodeImage(bytes)!;
  im = img.bakeOrientation(im);
  im = _limit(im, 1400);
  final out = img.Image(width: im.width, height: im.height, numChannels: 4);
  for (final p in im) {
    final l = 0.299 * p.r + 0.587 * p.g + 0.114 * p.b;
    // Fully clear above 215, fully solid below 150, soft edge between.
    final a = l >= 215 ? 0 : (l <= 150 ? 255 : ((215 - l) / 65 * 255).round());
    out.setPixelRgba(p.x, p.y, p.r, p.g, p.b, a);
  }
  return img.encodePng(_trim(out));
}

img.Image _trim(img.Image im) {
  var minX = im.width, minY = im.height, maxX = -1, maxY = -1;
  for (final p in im) {
    if (p.a > 20) {
      if (p.x < minX) minX = p.x.toInt();
      if (p.x > maxX) maxX = p.x.toInt();
      if (p.y < minY) minY = p.y.toInt();
      if (p.y > maxY) maxY = p.y.toInt();
    }
  }
  if (maxX < 0) return im;
  final pad = 6;
  minX = math.max(0, minX - pad);
  minY = math.max(0, minY - pad);
  maxX = math.min(im.width - 1, maxX + pad);
  maxY = math.min(im.height - 1, maxY + pad);
  return img.copyCrop(im, x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1);
}

Future<Uint8List> removeWhite(Uint8List bytes) => compute(_removeWhiteJob, bytes);

Uint8List _toPngJob(Uint8List bytes) {
  var im = img.bakeOrientation(img.decodeImage(bytes)!);
  return img.encodePng(_limit(im, 1400));
}

Future<Uint8List> toPng(Uint8List bytes) => compute(_toPngJob, bytes);

/// RGBA pixels (from a Flutter canvas) to JPEG.
Uint8List _rgbaToJpgJob(Map<String, Object> a) {
  final im = img.Image.fromBytes(
      width: a['w'] as int, height: a['h'] as int, bytes: (a['px'] as Uint8List).buffer, numChannels: 4, order: img.ChannelOrder.rgba);
  // Flatten on white in case anything is transparent.
  final out = img.Image(width: im.width, height: im.height);
  img.fill(out, color: img.ColorRgb8(255, 255, 255));
  img.compositeImage(out, im);
  return img.encodeJpg(out, quality: a['q'] as int);
}

Future<Uint8List> rgbaToJpg(Uint8List rgba, int w, int h, {int quality = 90}) =>
    compute(_rgbaToJpgJob, {'px': rgba, 'w': w, 'h': h, 'q': quality});

Uint8List _rgbaToPngJob(Map<String, Object> a) {
  final im = img.Image.fromBytes(
      width: a['w'] as int, height: a['h'] as int, bytes: (a['px'] as Uint8List).buffer, numChannels: 4, order: img.ChannelOrder.rgba);
  return img.encodePng(im);
}

Future<Uint8List> rgbaToPng(Uint8List rgba, int w, int h) => compute(_rgbaToPngJob, {'px': rgba, 'w': w, 'h': h});

/// Turns the paper background pure white: light grey / off-white paper and
/// faint light-blue specks become white. Real ink (dark or strongly
/// coloured, e.g. signatures, chops, highlights) is kept.
img.Image cleanBackground(img.Image im) {
  for (final p in im) {
    final r = p.r, g = p.g, b = p.b;
    final mx = math.max(r, math.max(g, b)), mn = math.min(r, math.min(g, b));
    final l = 0.299 * r + 0.587 * g + 0.114 * b;
    final greyish = mx - mn < 40 && l > 200;
    final faintBlue = b >= r && b >= g && l > 175 && mx - mn < 90;
    if (greyish || faintBlue) {
      p
        ..r = 255
        ..g = 255
        ..b = 255;
    }
  }
  return im;
}

/// JPEG for export, with optional size limit and background cleaning.
Uint8List _shrinkJob(Map<String, Object> a) {
  var im = _limit(_load(a['src'] as String), a['max'] as int);
  if (a['clean'] == true) im = cleanBackground(im);
  return img.encodeJpg(im, quality: a['q'] as int);
}

Future<Uint8List> shrinkForExport(String path, {required int maxSide, required int quality, bool clean = false}) =>
    compute(_shrinkJob, {'src': path, 'max': maxSide, 'q': quality, 'clean': clean});

/// KYC page: lays the given pictures on one A4 page at real-life size.
/// [items] are (path, widthMm, heightMm) in order: passport, IC front, IC back.
Uint8List _kycJob(Map<String, Object> a) {
  const dpi = 200.0;
  double mm(double v) => v / 25.4 * dpi;
  final pageW = mm(210).round(), pageH = mm(297).round();
  final page = img.Image(width: pageW, height: pageH);
  img.fill(page, color: img.ColorRgb8(255, 255, 255));
  final items = (a['items'] as List).cast<Map>();
  final title = a['title'] as String;
  var y = mm(20);
  if (title.isNotEmpty) {
    img.drawString(page, title, font: img.arial24, x: mm(15).round(), y: mm(10).round(), color: img.ColorRgb8(0, 0, 0));
  }
  // Passport (or any first big item) on its own row, cards two per row.
  final big = items.where((e) => e['kind'] == 'passport').toList();
  final cards = items.where((e) => e['kind'] != 'passport').toList();
  img.Image place(Map e, double wMm, double hMm) {
    var im = _load(e['path'] as String);
    // Fit the photo into the real-size box keeping its shape.
    final bw = mm(wMm), bh = mm(hMm);
    final s = math.min(bw / im.width, bh / im.height);
    return img.copyResize(im, width: (im.width * s).round(), height: (im.height * s).round(), interpolation: img.Interpolation.average);
  }

  for (final e in big) {
    // An open passport (two pages, e.g. from the 6-point straighten) is tall.
    final probe = _load(e['path'] as String);
    final tall = probe.height > probe.width * 0.9;
    final im = place(e, 125, tall ? 176 : 88);
    img.compositeImage(page, im, dstX: ((pageW - im.width) / 2).round(), dstY: y.round());
    y += im.height + mm(12);
  }
  for (var i = 0; i < cards.length; i += 2) {
    final row = cards.sublist(i, math.min(i + 2, cards.length)).map((e) => place(e, 85.6, 54)).toList();
    final gap = mm(10);
    final total = row.fold<double>(0, (s, im) => s + im.width) + gap * (row.length - 1);
    var x = (pageW - total) / 2;
    var rowH = 0;
    for (final im in row) {
      img.compositeImage(page, im, dstX: x.round(), dstY: y.round());
      x += im.width + gap;
      rowH = math.max(rowH, im.height);
    }
    y += rowH + mm(12);
  }
  return img.encodeJpg(page, quality: 90);
}

Future<Uint8List> composeKycA4(List<Map<String, String>> items, {String title = ''}) =>
    compute(_kycJob, {'items': items, 'title': title});
