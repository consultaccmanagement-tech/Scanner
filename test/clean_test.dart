import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:cosec_scan/imaging.dart';

void main() {
  test('clean background keeps ink, removes tint and faint blue dots', () {
    final im = img.Image(width: 6, height: 1);
    im.setPixelRgb(0, 0, 232, 230, 225); // grey paper
    im.setPixelRgb(1, 0, 190, 205, 235); // faint blue speck
    im.setPixelRgb(2, 0, 31, 63, 176); // blue ink
    im.setPixelRgb(3, 0, 20, 20, 20); // black text
    im.setPixelRgb(4, 0, 255, 235, 120); // yellow highlight
    im.setPixelRgb(5, 0, 192, 32, 31); // red chop
    final o = cleanBackground(im);
    expect(o.getPixel(0, 0).r, 255);
    expect(o.getPixel(1, 0).r, 255);
    expect(o.getPixel(2, 0).b, 176);
    expect(o.getPixel(3, 0).r, 20);
    expect(o.getPixel(4, 0).b, 120);
    expect(o.getPixel(5, 0).g, 32);
  });
}
