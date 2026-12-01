import 'package:flutter/material.dart';

/// Paleta estándar AutoCAD Color Index (ACI 1 - 255)
const Map<int, Color> _baseAciColors = {
  1: Color(0xFFFF0000), // Rojo
  2: Color(0xFFFFFF00), // Amarillo
  3: Color(0xFF00FF00), // Verde
  4: Color(0xFF00FFFF), // Cian
  5: Color(0xFF0000FF), // Azul
  6: Color(0xFFFF00FF), // Magenta
  7: Color(0xFFFFFFFF), // Blanco / Negro automático según fondo
  8: Color(0xFF808080), // Gris oscuro
  9: Color(0xFFC0C0C0), // Gris claro
  10: Color(0xFFFF0000),
  11: Color(0xFFFF7F7F),
  12: Color(0xFFCC0000),
  13: Color(0xFFCC6666),
  14: Color(0xFF990000),
  20: Color(0xFFFF3F00),
  21: Color(0xFFFF9F7F),
  30: Color(0xFFFF7F00),
  31: Color(0xFFFFBF7F),
  40: Color(0xFFFFBF00),
  41: Color(0xFFFFDF7F),
  50: Color(0xFFFFFF00),
  51: Color(0xFFFFFF7F),
  60: Color(0xFFBFFF00),
  70: Color(0xFF7FFF00),
  80: Color(0xFF3FFF00),
  90: Color(0xFF00FF00),
  91: Color(0xFF7FFF7F),
  100: Color(0xFF00FF3F),
  110: Color(0xFF00FF7F),
  120: Color(0xFF00FFBF),
  130: Color(0xFF00FFFF),
  131: Color(0xFF7FFFFF),
  140: Color(0xFF00BFFF),
  141: Color(0xFF7FDFFF),
  150: Color(0xFF007FFF),
  151: Color(0xFF7FBFFF),
  160: Color(0xFF003FFF),
  170: Color(0xFF0000FF),
  171: Color(0xFF7F7FFF),
  180: Color(0xFF3F00FF),
  190: Color(0xFF7F00FF),
  200: Color(0xFFBF00FF),
  210: Color(0xFFFF00FF),
  211: Color(0xFFFF7FFF),
  220: Color(0xFFFF00BF),
  230: Color(0xFFFF007F),
  240: Color(0xFFFF003F),
  250: Color(0xFF333333),
  251: Color(0xFF505050),
  252: Color(0xFF696969),
  253: Color(0xFF828282),
  254: Color(0xFFBEBEBE),
  255: Color(0xFFFFFFFF),
};

Color resolveAciColor(int aci, Color backgroundColor) {
  final int index = aci.abs();
  if (index == 7 || index == 0) {
    final bool isLightBackground = backgroundColor.computeLuminance() > 0.45;
    return isLightBackground ? const Color(0xFF000000) : const Color(0xFFFFFFFF);
  }
  if (_baseAciColors.containsKey(index)) {
    return _baseAciColors[index]!;
  }
  if (index >= 10 && index <= 249) {
    final int hueStep = (index - 10) ~/ 10;
    final int shade = (index - 10) % 10;
    final double hue = (hueStep * 15.0) % 360.0;
    final double lightness = (0.55 - (shade ~/ 2) * 0.08).clamp(0.15, 0.85);
    final double saturation = shade.isOdd ? 0.55 : 1.0;
    return HSLColor.fromAHSL(1.0, hue, saturation, lightness).toColor();
  }
  return backgroundColor.computeLuminance() > 0.45
      ? const Color(0xFF000000)
      : const Color(0xFFFFFFFF);
}
