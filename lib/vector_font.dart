import 'dart:math' as math;
import 'dart:ui';

/// Fuente vectorial ultraligera estilo AutoCAD (simplex.shx).
/// Convierte caracteres en trazos dentro de un Path para renderizado masivo en GPU sin TextPainter.
class CadVectorFont {
  // Cada glifo está definido en una cuadrícula normalizada X:[0..4], Y:[0..6] (Y hacia arriba en CAD)
  static const Map<String, List<List<double>>> _glyphs = {
    'A': [[0,0, 2,6, 4,0], [0.8,2, 3.2,2]],
    'B': [[0,0, 0,6, 2.8,6, 3.8,5.2, 3.8,4, 2.8,3.2, 0,3.2], [2.8,3.2, 4,2.4, 4,0.8, 2.8,0, 0,0]],
    'C': [[4,5, 3,6, 1,6, 0,5, 0,1, 1,0, 3,0, 4,1]],
    'D': [[0,0, 0,6, 2.5,6, 4,4.5, 4,1.5, 2.5,0, 0,0]],
    'E': [[4,6, 0,6, 0,0, 4,0], [0,3, 3,3]],
    'F': [[4,6, 0,6, 0,0], [0,3, 3,3]],
    'G': [[4,5, 3,6, 1,6, 0,5, 0,1, 1,0, 3,0, 4,1, 4,2.8, 2.2,2.8]],
    'H': [[0,0, 0,6], [4,0, 4,6], [0,3, 4,3]],
    'I': [[1,6, 3,6], [2,6, 2,0], [1,0, 3,0]],
    'J': [[1,6, 4,6], [3,6, 3,1, 2,0, 1,0, 0,1]],
    'K': [[0,0, 0,6], [4,6, 0,2.5, 4,0]],
    'L': [[0,6, 0,0, 4,0]],
    'M': [[0,0, 0,6, 2,2.5, 4,6, 4,0]],
    'N': [[0,0, 0,6, 4,0, 4,6]],
    'Ñ': [[0,0, 0,6, 4,0, 4,6], [0.6,7.0, 1.5,7.5, 2.5,6.8, 3.4,7.3]],
    'O': [[1,0, 0,1, 0,5, 1,6, 3,6, 4,5, 4,1, 3,0, 1,0]],
    'P': [[0,0, 0,6, 2.8,6, 4,5, 4,4, 2.8,3, 0,3]],
    'Q': [[1,0, 0,1, 0,5, 1,6, 3,6, 4,5, 4,1, 3,0, 1,0], [2.4,1.8, 4.2,-0.3]],
    'R': [[0,0, 0,6, 2.8,6, 4,5, 4,4, 2.8,3, 0,3], [2.2,3, 4,0]],
    'S': [[4,5, 3,6, 1,6, 0,5, 0,4, 1,3.2, 3,2.8, 4,2, 4,1, 3,0, 1,0, 0,1]],
    'T': [[0,6, 4,6], [2,6, 2,0]],
    'U': [[0,6, 0,1, 1,0, 3,0, 4,1, 4,6]],
    'V': [[0,6, 2,0, 4,6]],
    'W': [[0,6, 1,0, 2,3.5, 3,0, 4,6]],
    'X': [[0,6, 4,0], [4,6, 0,0]],
    'Y': [[0,6, 2,3, 4,6], [2,3, 2,0]],
    'Z': [[0,6, 4,6, 0,0, 4,0]],
    '0': [[1,0, 0,1, 0,5, 1,6, 3,6, 4,5, 4,1, 3,0, 1,0], [0.6,1, 3.4,5]],
    '1': [[1,4.8, 2,6, 2,0], [0.8,0, 3.2,0]],
    '2': [[0,4.8, 1,6, 3,6, 4,5, 4,3.8, 0,0, 4,0]],
    '3': [[0,5, 1,6, 3,6, 4,5, 4,4, 3,3.2, 1.8,3.2], [3,3.2, 4,2.4, 4,1, 3,0, 1,0, 0,1]],
    '4': [[3,0, 3,6, 0,2, 4,2]],
    '5': [[4,6, 0.5,6, 0.2,3.4, 3,3.4, 4,2.4, 4,1, 3,0, 1,0, 0,1]],
    '6': [[3.8,5.2, 2.8,6, 1,6, 0,4.8, 0,1, 1,0, 3,0, 4,1, 4,2.4, 3,3.2, 1,3.2, 0,2.4]],
    '7': [[0,6, 4,6, 1.5,0]],
    '8': [[1,3.2, 0,4, 0,5, 1,6, 3,6, 4,5, 4,4, 3,3.2, 1,3.2, 0,2.4, 0,1, 1,0, 3,0, 4,1, 4,2.4, 3,3.2]],
    '9': [[0.2,0.8, 1.2,0, 3,0, 4,1.2, 4,5, 3,6, 1,6, 0,5, 0,3.6, 1,2.8, 3,2.8, 4,3.6]],
    '.': [[1.8,0, 2.2,0, 2.2,0.4, 1.8,0.4, 1.8,0]],
    ',': [[2.2,0.5, 2.2,0, 1.5,-0.8]],
    ':': [[1.8,1, 2.2,1, 2.2,1.4, 1.8,1.4, 1.8,1], [1.8,4, 2.2,4, 2.2,4.4, 1.8,4.4, 1.8,4]],
    ';': [[1.8,4, 2.2,4, 2.2,4.4, 1.8,4.4, 1.8,4], [2.2,1, 2.2,0.3, 1.5,-0.5]],
    '-': [[0.5,3, 3.5,3]],
    '_': [[0,0, 4,0]],
    '+': [[0.5,3, 3.5,3], [2,1.5, 2,4.5]],
    '=': [[0.5,2.2, 3.5,2.2], [0.5,3.8, 3.5,3.8]],
    '/': [[0.5,0, 3.5,6]],
    '\\': [[0.5,6, 3.5,0]],
    '(': [[3,6, 1.5,4.5, 1.5,1.5, 3,0]],
    ')': [[1,6, 2.5,4.5, 2.5,1.5, 1,0]],
    '[': [[3,6, 1.5,6, 1.5,0, 3,0]],
    ']': [[1,6, 2.5,6, 2.5,0, 1,0]],
    '"': [[1.3,6, 1.3,4.2], [2.7,6, 2.7,4.2]],
    "'": [[2,6, 2,4.2]],
    '°': [[1.5,5.5, 1.5,4.5, 2.5,4.5, 2.5,5.5, 1.5,5.5]],
    'Ø': [[1,0.5, 0,1.5, 0,4.5, 1,5.5, 3,5.5, 4,4.5, 4,1.5, 3,0.5, 1,0.5], [0,0, 4,6]],
    '±': [[0.5,3.8, 3.5,3.8], [2,2.3, 2,5.3], [0.5,1.0, 3.5,1.0]],
    '%': [[0.5,0, 3.5,6], [0.5,5.5, 1.3,5.5, 1.3,4.7, 0.5,4.7, 0.5,5.5], [2.7,1.3, 3.5,1.3, 3.5,0.5, 2.7,0.5, 2.7,1.3]],
    '#': [[1.2,0, 1.8,6], [2.8,0, 3.4,6], [0.2,2, 3.8,2], [0.4,4, 4,4]],
    '*': [[2,1.5, 2,4.5], [0.7,2.2, 3.3,3.8], [0.7,3.8, 3.3,2.2]],
    '&': [[4,0, 0.8,4, 0.8,5.2, 1.6,6, 2.6,6, 3.2,5.2, 3.2,4.4, 0.4,2, 0.4,0.8, 1.4,0, 2.8,0, 4,1.8]],
    '!': [[2,6, 2,1.8], [1.8,0.4, 2.2,0.4, 2.2,0, 1.8,0, 1.8,0.4]],
    '?': [[0.5,4.8, 1.3,6, 2.8,6, 3.6,5, 3.6,4, 2,2.8, 2,1.8], [1.8,0.4, 2.2,0.4, 2.2,0, 1.8,0, 1.8,0.4]],
    '@': [[3.2,1.5, 2.6,1.2, 1.6,1.2, 1.2,1.8, 1.2,3.4, 1.8,4, 2.8,4, 3.2,3.4, 3.2,1.5, 3.8,1.5, 4,2.2, 4,4.6, 3,5.8, 1,5.8, 0,4.6, 0,1.4, 1,0.2, 3.2,0.2]],
  };

  /// Normaliza acentos para mapearlos a su glifo vectorial sin perder legibilidad
  static String _normalizeChar(String ch) {
    switch (ch) {
      case 'á':
      case 'Á':
      case 'à':
      case 'À':
        return 'A';
      case 'é':
      case 'É':
      case 'è':
      case 'È':
        return 'E';
      case 'í':
      case 'Í':
        return 'I';
      case 'ó':
      case 'Ó':
        return 'O';
      case 'ú':
      case 'Ú':
      case 'ü':
      case 'Ü':
        return 'U';
      case 'ñ':
      case 'Ñ':
        return 'Ñ';
      case 'ø':
      case 'Ø':
        return 'Ø';
      default:
        return ch.toUpperCase();
    }
  }

  /// Agrega los trazos vectoriales de [text] directamente a [path] en coordenadas de pantalla.
  static void addTextToPath(
    Path path, {
    required String text,
    required double originX,
    required double originY,
    required double fontSizePx,
    required double rotationRad,
  }) {
    if (text.isEmpty || fontSizePx < 2.2) return;

    final double scale = fontSizePx / 6.0;
    final double charAdvance = 5.2 * scale;
    final double lineAdvance = 8.4 * scale;
    final double cosA = math.cos(rotationRad);
    final double sinA = math.sin(rotationRad);

    double cursorX = 0.0;
    double cursorY = 0.0;

    for (int i = 0; i < text.length; i++) {
      final rawCh = text[i];
      if (rawCh == '\n') {
        cursorX = 0.0;
        cursorY -= lineAdvance;
        continue;
      }
      if (rawCh == ' ' || rawCh == '\t') {
        cursorX += charAdvance * 0.85;
        continue;
      }

      final ch = _normalizeChar(rawCh);
      final strokes = _glyphs[ch];
      if (strokes != null) {
        for (final poly in strokes) {
          if (poly.length < 4) continue;
          for (int p = 0; p + 1 < poly.length; p += 2) {
            final lx = cursorX + poly[p] * scale;
            final ly = cursorY + poly[p + 1] * scale;
            // En pantalla Y crece hacia abajo; rotamos en espacio CAD (Y arriba) y proyectamos
            final rx = lx * cosA - ly * sinA;
            final ry = lx * sinA + ly * cosA;
            final sx = originX + rx;
            final sy = originY - ry;
            if (p == 0) {
              path.moveTo(sx, sy);
            } else {
              path.lineTo(sx, sy);
            }
          }
        }
      }
      cursorX += charAdvance;
    }
  }
}
