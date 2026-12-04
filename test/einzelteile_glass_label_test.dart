import 'package:configurator_admin/features/calculator/presentation/model_geometry_preview.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('glass kind label of the Einzelteile preview from article names', () {
    expect(einzelteileGlassLabel('VSG-Glas Klar 8 mm'), 'VSG 8 mm klar');
    expect(einzelteileGlassLabel('VSG 8 mm 44.2 Klar 6000 x 3210'), 'VSG 8 mm klar');
    expect(einzelteileGlassLabel('VSG-Glas Dunkelgrau 8 mm, max. L 2500 mm'), 'VSG 8 mm dunkelgrau');
    expect(einzelteileGlassLabel('TG-PROTECT TVG Klar 88.4 (TVG/TVG)'), 'TG-PROTECT TVG 88.4 klar');
    expect(einzelteileGlassLabel('VSG aus ESG Glas Matt 88.2'), 'VSG aus ESG 88.2 matt');
    expect(einzelteileGlassLabel('Float 10 mm Dark Gray 2250x3300'), 'Float 10 mm dark gray');
  });
}
