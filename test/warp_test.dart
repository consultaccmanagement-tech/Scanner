import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:cosec_scan/warp.dart';

void main() {
  test('6-point: bent passport halves flatten', () async {
    final im = img.Image(width: 1000, height: 1400);
    img.fill(im, color: img.ColorRgb8(255, 255, 255));
    // Top half quad (blue) and bottom half quad (red), skewed differently, sharing the fold.
    final tl = img.Point(200, 150), tr = img.Point(850, 100), fr = img.Point(900, 700), fl = img.Point(120, 720);
    final br = img.Point(820, 1300), bl = img.Point(180, 1250);
    img.fillPolygon(im, vertices: [tl, tr, fr, fl], color: img.ColorRgb8(0, 0, 255));
    img.fillPolygon(im, vertices: [fl, fr, br, bl], color: img.ColorRgb8(255, 0, 0));
    final p = '${Directory.systemTemp.path}/bent.jpg';
    File(p).writeAsBytesSync(img.encodeJpg(im, quality: 95));
    List<double> f(img.Point q) => [q.x / 1000, q.y / 1400];
    final out = img.decodeJpg(await warpFile(p, [...f(tl), ...f(tr), ...f(fr), ...f(br), ...f(bl), ...f(fl)], passport: true))!;
    File('${Directory.systemTemp.path}/flat.jpg').writeAsBytesSync(img.encodeJpg(out));
    int bad = 0, n = 0;
    for (var y = 8; y < out.height - 8; y += 7) {
      for (var x = 8; x < out.width - 8; x += 7) {
        final px = out.getPixel(x, y);
        final topHalf = y < out.height / 2;
        if (topHalf ? (px.b < 180 || px.r > 80) : (px.r < 180 || px.b > 80)) bad++;
        n++;
      }
    }
    expect(bad / n, lessThan(0.03));
    expect((out.height / out.width - 176 / 125).abs(), lessThan(0.01));
  });
  test('4-point', () async {
    final im = img.Image(width: 800, height: 600);
    img.fill(im, color: img.ColorRgb8(255, 255, 255));
    final q = [img.Point(100, 80), img.Point(700, 120), img.Point(650, 520), img.Point(150, 560)];
    img.fillPolygon(im, vertices: q, color: img.ColorRgb8(0, 160, 0));
    final p = '${Directory.systemTemp.path}/quad.jpg';
    File(p).writeAsBytesSync(img.encodeJpg(im, quality: 95));
    final out = img.decodeJpg(await warpFile(p, [for (final v in q) ...[v.x / 800, v.y / 600]]))!;
    var bad = 0, n = 0;
    for (var y = 6; y < out.height - 6; y += 5) {
      for (var x = 6; x < out.width - 6; x += 5) {
        if (out.getPixel(x, y).g < 120 || out.getPixel(x, y).r > 80) bad++;
        n++;
      }
    }
    expect(bad / n, lessThan(0.03));
  });
}
