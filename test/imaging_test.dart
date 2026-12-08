import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:cosec_scan/imaging.dart';

void main() {
  test('filters, crop, glare, kyc', () async {
    final im = img.Image(width: 800, height: 1100);
    img.fill(im, color: img.ColorRgb8(200, 190, 170));
    img.fillRect(im, x1: 100, y1: 100, x2: 600, y2: 130, color: img.ColorRgb8(30, 30, 30));
    img.fillRect(im, x1: 100, y1: 300, x2: 300, y2: 400, color: img.ColorRgb8(200, 30, 30));
    final p = '${Directory.systemTemp.path}/t.jpg';
    File(p).writeAsBytesSync(img.encodeJpg(im));
    for (final f in filterNames) {
      final b = await filterFile(p, f, maxSide: 600);
      final o = img.decodeJpg(b)!;
      expect(o.width, lessThanOrEqualTo(600));
      if (f == 'Magic colour' || f == 'B&W') {
        final bg = o.getPixel(10, 10);
        expect(bg.r, greaterThan(240), reason: f);
        expect(o.getPixel(150, 62).r, lessThan(80), reason: f);
      }
      File('${Directory.systemTemp.path}/out_${f.replaceAll(' ', '_').replaceAll('&', '')}.jpg').writeAsBytesSync(b);
    }
    final c = img.decodeJpg(await cropFraction(p, 0.1, 0.1, 0.5, 0.5))!;
    expect(c.width, 400);
    expect(await glareFraction(p), lessThan(0.01));
    final k = img.decodeJpg(await composeKycA4([
      {'path': p, 'kind': 'passport'}, {'path': p, 'kind': 'icFront'}, {'path': p, 'kind': 'icBack'}
    ], title: 'TAN AH KOW (A1234567)'))!;
    expect(k.width, 1654);
    File('${Directory.systemTemp.path}/kyc.jpg').writeAsBytesSync(img.encodeJpg(k));
  });
}
