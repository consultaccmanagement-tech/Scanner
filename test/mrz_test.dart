import 'package:flutter_test/flutter_test.dart';
import 'package:cosec_scan/passport.dart';

void main() {
  test('ICAO sample', () {
    final m = parseMrz('PASSPORT\nP<UTOERIKSSON<<ANNA<MARIA<<<<<<<<<<<<<<<<<<<\nL898902C36UTO7408122F1204159ZE184226B<<<<<10\n')!;
    expect(m.surname, 'ERIKSSON');
    expect(m.givenNames, 'ANNA MARIA');
    expect(m.number, 'L898902C3');
    expect(m.numberOk, true);
    expect(m.birthOk, true);
    expect(m.expiryOk, true);
    expect(m.nationality, 'UTO');
    expect(m.birth, DateTime(1974, 8, 12));
  });
  test('OCR noise: spaces and O for 0', () {
    final m = parseMrz('P<MYSTAN<<AH KOW<<<<<<<<<<<<<<<<<<<<<<<<<<<<\nA1234567<4MYS85O1O17M3O12319<<<<<<<<<<<<<<02\n')!;
    expect(m.surname, 'TAN');
    expect(m.number, 'A1234567');
    expect(m.birth, DateTime(1985, 1, 1));
  });
}
