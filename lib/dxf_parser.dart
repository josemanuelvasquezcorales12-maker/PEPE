import 'dart:math' as math;
import 'dart:ui';

class CadLayer {
  final String name;
  final int aciColor;
  final int lineweightRaw; // Centésimas de mm (ej. 30 = 0.30 mm), -3 = Default
  bool isVisible;

  CadLayer({
    required this.name,
    this.aciColor = 7,
    this.lineweightRaw = -3,
    this.isVisible = true,
  });

  double get lineweightMm =>
      lineweightRaw >= 0 ? lineweightRaw / 100.0 : 0.25;
}

abstract class CadEntity {
  final String layerName;
  final int aciColor; // 256 = ByLayer, 0 = ByBlock
  final int lineweightRaw; // -1 = ByLayer, -2 = ByBlock, -3 = Default, >=0 = 1/100 mm

  const CadEntity({
    required this.layerName,
    this.aciColor = 256,
    this.lineweightRaw = -1,
  });

  Rect getBounds();
}

class CadLine extends CadEntity {
  final double x1, y1, x2, y2;

  const CadLine({
    required super.layerName,
    super.aciColor,
    super.lineweightRaw,
    required this.x1,
    required this.y1,
    required this.x2,
    required this.y2,
  });

  @override
  Rect getBounds() => Rect.fromLTRB(
        math.min(x1, x2),
        math.min(y1, y2),
        math.max(x1, x2),
        math.max(y1, y2),
      );
}

class CadPolyline extends CadEntity {
  final List<Offset> points;
  final List<double> bulges;
  final bool isClosed;

  const CadPolyline({
    required super.layerName,
    super.aciColor,
    super.lineweightRaw,
    required this.points,
    this.bulges = const [],
    this.isClosed = false,
  });

  @override
  Rect getBounds() {
    if (points.isEmpty) return Rect.zero;
    double minX = points.first.dx, maxX = points.first.dx;
    double minY = points.first.dy, maxY = points.first.dy;
    for (final p in points) {
      if (p.dx < minX) minX = p.dx;
      if (p.dx > maxX) maxX = p.dx;
      if (p.dy < minY) minY = p.dy;
      if (p.dy > maxY) maxY = p.dy;
    }
    return Rect.fromLTRB(minX, minY, maxX, maxY);
  }
}

class CadCircle extends CadEntity {
  final double cx, cy, radius;

  const CadCircle({
    required super.layerName,
    super.aciColor,
    super.lineweightRaw,
    required this.cx,
    required this.cy,
    required this.radius,
  });

  @override
  Rect getBounds() =>
      Rect.fromLTRB(cx - radius, cy - radius, cx + radius, cy + radius);
}

class CadArc extends CadEntity {
  final double cx, cy, radius, startAngleDeg, endAngleDeg;

  const CadArc({
    required super.layerName,
    super.aciColor,
    super.lineweightRaw,
    required this.cx,
    required this.cy,
    required this.radius,
    required this.startAngleDeg,
    required this.endAngleDeg,
  });

  @override
  Rect getBounds() =>
      Rect.fromLTRB(cx - radius, cy - radius, cx + radius, cy + radius);
}

class CadEllipse extends CadEntity {
  final double cx, cy, majorX, majorY, ratio, startParam, endParam;

  const CadEllipse({
    required super.layerName,
    super.aciColor,
    super.lineweightRaw,
    required this.cx,
    required this.cy,
    required this.majorX,
    required this.majorY,
    required this.ratio,
    this.startParam = 0.0,
    this.endParam = math.pi * 2.0,
  });

  @override
  Rect getBounds() {
    final r = math.sqrt(majorX * majorX + majorY * majorY);
    return Rect.fromLTRB(cx - r, cy - r, cx + r, cy + r);
  }
}

class CadText extends CadEntity {
  final double x, y, height, rotationDeg;
  final String text;

  const CadText({
    required super.layerName,
    super.aciColor,
    super.lineweightRaw,
    required this.x,
    required this.y,
    required this.height,
    required this.text,
    this.rotationDeg = 0.0,
  });

  @override
  Rect getBounds() => Rect.fromLTWH(x, y, text.length * height * 0.6, height);
}

class CadInsert extends CadEntity {
  final String blockName;
  final double x, y, scaleX, scaleY, rotationDeg;

  const CadInsert({
    required super.layerName,
    super.aciColor,
    super.lineweightRaw,
    required this.blockName,
    required this.x,
    required this.y,
    this.scaleX = 1.0,
    this.scaleY = 1.0,
    this.rotationDeg = 0.0,
  });

  @override
  Rect getBounds() => Rect.fromLTWH(x, y, 0.1, 0.1);
}

class CadBlock {
  final String name;
  final double baseX, baseY;
  final List<CadEntity> entities;

  const CadBlock({
    required this.name,
    this.baseX = 0.0,
    this.baseY = 0.0,
    required this.entities,
  });
}

class CadDocument {
  final String fileName;
  final Map<String, CadLayer> layers;
  final Map<String, CadBlock> blocks;
  final List<CadEntity> entities;
  final Rect bounds;

  CadDocument({
    required this.fileName,
    required this.layers,
    required this.blocks,
    required this.entities,
    required this.bounds,
  });

  /// Plano de demostración con grosores reales (0.13 mm a 0.50 mm)
  factory CadDocument.sample() {
    final layers = <String, CadLayer>{
      'MUROS_ESTRUCTURA': CadLayer(name: 'MUROS_ESTRUCTURA', aciColor: 7, lineweightRaw: 50),
      'TUBERIA_PRINCIPAL': CadLayer(name: 'TUBERIA_PRINCIPAL', aciColor: 4, lineweightRaw: 40),
      'TUBERIA_SECUNDARIA': CadLayer(name: 'TUBERIA_SECUNDARIA', aciColor: 5, lineweightRaw: 25),
      'EJES_REFERENCIA': CadLayer(name: 'EJES_REFERENCIA', aciColor: 1, lineweightRaw: 13),
      'ACCESORIOS_VALVULAS': CadLayer(name: 'ACCESORIOS_VALVULAS', aciColor: 2, lineweightRaw: 30),
      'TEXTOS_COTAS': CadLayer(name: 'TEXTOS_COTAS', aciColor: 3, lineweightRaw: 18),
    };

    final entities = <CadEntity>[
      const CadPolyline(
        layerName: 'MUROS_ESTRUCTURA',
        points: [Offset(0, 0), Offset(120, 0), Offset(120, 80), Offset(0, 80)],
        isClosed: true,
      ),
      const CadPolyline(
        layerName: 'MUROS_ESTRUCTURA',
        points: [Offset(6, 6), Offset(114, 6), Offset(114, 74), Offset(6, 74)],
        isClosed: true,
      ),
      const CadLine(layerName: 'EJES_REFERENCIA', x1: -10, y1: 40, x2: 130, y2: 40),
      const CadLine(layerName: 'EJES_REFERENCIA', x1: 60, y1: -10, x2: 60, y2: 90),
      const CadLine(layerName: 'TUBERIA_PRINCIPAL', x1: -10, y1: 42.5, x2: 130, y2: 42.5),
      const CadLine(layerName: 'TUBERIA_PRINCIPAL', x1: -10, y1: 37.5, x2: 130, y2: 37.5),
      const CadLine(layerName: 'TUBERIA_SECUNDARIA', x1: 60, y1: 42.5, x2: 60, y2: 90),
      const CadLine(layerName: 'TUBERIA_SECUNDARIA', x1: 63, y1: 42.5, x2: 63, y2: 90),
      const CadPolyline(
        layerName: 'ACCESORIOS_VALVULAS',
        points: [Offset(32, 33), Offset(44, 47), Offset(44, 33), Offset(32, 47)],
        isClosed: true,
      ),
      const CadCircle(layerName: 'ACCESORIOS_VALVULAS', cx: 38, cy: 40, radius: 9),
      const CadArc(
        layerName: 'ACCESORIOS_VALVULAS',
        cx: 60,
        cy: 42.5,
        radius: 12,
        startAngleDeg: 0,
        endAngleDeg: 90,
      ),
      const CadText(
        layerName: 'TEXTOS_COTAS',
        x: 10,
        y: 62,
        height: 4.5,
        text: 'LECTOR PARA CHAVIN - VISOR DWG NATIVO',
      ),
      const CadText(
        layerName: 'TEXTOS_COTAS',
        x: 12,
        y: 22,
        height: 3.5,
        text: 'LINEA IMPULSION DN 150mm (GROSOR 0.40mm)',
      ),
      const CadText(
        layerName: 'TEXTOS_COTAS',
        x: 12,
        y: 14,
        height: 3.2,
        text: 'PULSA "ACOTAR" PARA MEDIR LONGITUDES',
      ),
    ];

    return CadDocument(
      fileName: 'Plano_Demo_Chavin.dwg',
      layers: layers,
      blocks: const {},
      entities: entities,
      bounds: const Rect.fromLTRB(-15, -18, 138, 95),
    );
  }
}

class DxfParser {
  static CadDocument parse(String content, {String fileName = 'Plano.dwg'}) {
    final rawLines = content.split(RegExp(r'\r?\n'));
    final pairs = <MapEntry<int, String>>[];

    for (int i = 0; i + 1 < rawLines.length; i += 2) {
      final code = int.tryParse(rawLines[i].trim());
      if (code != null) {
        pairs.add(MapEntry(code, rawLines[i + 1].trim()));
      }
    }

    final layers = <String, CadLayer>{
      '0': CadLayer(name: '0', aciColor: 7, lineweightRaw: -3),
    };
    final blocks = <String, CadBlock>{};
    final entities = <CadEntity>[];

    String currentSection = '';
    int i = 0;

    while (i < pairs.length) {
      final code = pairs[i].key;
      final val = pairs[i].value;

      if (code == 0 && val == 'SECTION') {
        if (i + 1 < pairs.length && pairs[i + 1].key == 2) {
          currentSection = pairs[i + 1].value.toUpperCase();
          i += 2;
          continue;
        }
      } else if (code == 0 && val == 'ENDSEC') {
        currentSection = '';
        i++;
        continue;
      }

      if (currentSection == 'TABLES') {
        if (code == 0 && val == 'LAYER') {
          i = _parseLayer(pairs, i + 1, layers);
          continue;
        }
      } else if (currentSection == 'BLOCKS') {
        if (code == 0 && val == 'BLOCK') {
          i = _parseBlock(pairs, i + 1, blocks, layers);
          continue;
        }
      } else if (currentSection == 'ENTITIES') {
        if (code == 0) {
          final res = _parseEntity(pairs, i, layers);
          if (res.entity != null) {
            entities.add(res.entity!);
          }
          i = res.nextIndex;
          continue;
        }
      }
      i++;
    }

    final bounds = _computeDocumentBounds(entities, blocks);
    return CadDocument(
      fileName: fileName,
      layers: layers,
      blocks: blocks,
      entities: entities,
      bounds: bounds,
    );
  }

  static int _parseLayer(
    List<MapEntry<int, String>> pairs,
    int start,
    Map<String, CadLayer> layers,
  ) {
    String name = '0';
    int color = 7;
    int lw = -3;
    int flags = 0;

    int i = start;
    while (i < pairs.length && pairs[i].key != 0) {
      final c = pairs[i].key;
      final v = pairs[i].value;
      switch (c) {
        case 2:
          name = v;
          break;
        case 62:
          color = int.tryParse(v) ?? 7;
          break;
        case 370:
          lw = int.tryParse(v) ?? -3;
          break;
        case 70:
          flags = int.tryParse(v) ?? 0;
          break;
      }
      i++;
    }

    layers[name] = CadLayer(
      name: name,
      aciColor: color.abs(),
      lineweightRaw: lw,
      isVisible: color >= 0 && (flags & 1) == 0,
    );
    return i;
  }

  static int _parseBlock(
    List<MapEntry<int, String>> pairs,
    int start,
    Map<String, CadBlock> blocks,
    Map<String, CadLayer> layers,
  ) {
    String name = '';
    double baseX = 0.0, baseY = 0.0;
    int i = start;

    while (i < pairs.length && pairs[i].key != 0) {
      final c = pairs[i].key;
      final v = pairs[i].value;
      if (c == 2) name = v;
      if (c == 10) baseX = double.tryParse(v) ?? 0.0;
      if (c == 20) baseY = double.tryParse(v) ?? 0.0;
      i++;
    }

    final blockEntities = <CadEntity>[];
    while (i < pairs.length) {
      if (pairs[i].key == 0 && pairs[i].value == 'ENDBLK') {
        i++;
        while (i < pairs.length && pairs[i].key != 0) {
          i++;
        }
        break;
      }
      if (pairs[i].key == 0) {
        final res = _parseEntity(pairs, i, layers);
        if (res.entity != null) blockEntities.add(res.entity!);
        i = res.nextIndex;
      } else {
        i++;
      }
    }

    if (name.isNotEmpty) {
      blocks[name] = CadBlock(
        name: name,
        baseX: baseX,
        baseY: baseY,
        entities: blockEntities,
      );
    }
    return i;
  }

  static _EntityParseResult _parseEntity(
    List<MapEntry<int, String>> pairs,
    int index,
    Map<String, CadLayer> layers,
  ) {
    final type = pairs[index].value.toUpperCase();
    int i = index + 1;

    String layer = '0';
    int color = 256; // ByLayer
    int lw = -1; // ByLayer

    double x1 = 0, y1 = 0, x2 = 0, y2 = 0;
    double radius = 0, startAng = 0, endAng = 360;
    double height = 2.5, rot = 0, scaleX = 1.0, scaleY = 1.0;
    double ratio = 1.0, startParam = 0.0, endParam = math.pi * 2.0;
    int flags = 0;
    String text = '';
    String blockName = '';

    final polyPoints = <Offset>[];
    final polyBulges = <double>[];
    double? pendingX;

    while (i < pairs.length && pairs[i].key != 0) {
      final c = pairs[i].key;
      final v = pairs[i].value;

      switch (c) {
        case 8:
          layer = v;
          layers.putIfAbsent(layer, () => CadLayer(name: layer));
          break;
        case 62:
          color = int.tryParse(v) ?? 256;
          break;
        case 370:
          lw = int.tryParse(v) ?? -1;
          break;
        case 10:
          final val = double.tryParse(v) ?? 0.0;
          x1 = val;
          if (type == 'LWPOLYLINE' || type == 'SPLINE') {
            if (pendingX != null) {
              polyPoints.add(Offset(pendingX, 0));
              polyBulges.add(0.0);
            }
            pendingX = val;
          }
          break;
        case 20:
          final val = double.tryParse(v) ?? 0.0;
          y1 = val;
          if ((type == 'LWPOLYLINE' || type == 'SPLINE') && pendingX != null) {
            polyPoints.add(Offset(pendingX, val));
            polyBulges.add(0.0);
            pendingX = null;
          }
          break;
        case 42:
          if (type == 'LWPOLYLINE' && polyBulges.isNotEmpty) {
            polyBulges[polyBulges.length - 1] = double.tryParse(v) ?? 0.0;
          } else if (type == 'INSERT') {
            scaleY = double.tryParse(v) ?? 1.0;
          }
          break;
        case 11:
          x2 = double.tryParse(v) ?? 0.0;
          break;
        case 21:
          y2 = double.tryParse(v) ?? 0.0;
          break;
        case 40:
          radius = double.tryParse(v) ?? 0.0;
          height = radius > 0 ? radius : 2.5;
          ratio = radius > 0 ? radius : 1.0;
          break;
        case 41:
          scaleX = double.tryParse(v) ?? 1.0;
          startParam = scaleX;
          break;
        case 50:
          startAng = double.tryParse(v) ?? 0.0;
          rot = startAng;
          break;
        case 51:
          endAng = double.tryParse(v) ?? 360.0;
          break;
        case 70:
          flags = int.tryParse(v) ?? 0;
          break;
        case 1:
        case 3:
          text += v;
          break;
        case 2:
          blockName = v;
          break;
      }
      i++;
    }

    if (type == 'POLYLINE') {
      while (i < pairs.length) {
        if (pairs[i].key == 0 && pairs[i].value == 'SEQEND') {
          i++;
          while (i < pairs.length && pairs[i].key != 0) {
            i++;
          }
          break;
        }
        if (pairs[i].key == 0 && pairs[i].value == 'VERTEX') {
          i++;
          double vx = 0, vy = 0, vb = 0;
          while (i < pairs.length && pairs[i].key != 0) {
            if (pairs[i].key == 10) vx = double.tryParse(pairs[i].value) ?? 0;
            if (pairs[i].key == 20) vy = double.tryParse(pairs[i].value) ?? 0;
            if (pairs[i].key == 42) vb = double.tryParse(pairs[i].value) ?? 0;
            i++;
          }
          polyPoints.add(Offset(vx, vy));
          polyBulges.add(vb);
        } else {
          i++;
        }
      }
      return _EntityParseResult(
        CadPolyline(
          layerName: layer,
          aciColor: color,
          lineweightRaw: lw,
          points: polyPoints,
          bulges: polyBulges,
          isClosed: (flags & 1) == 1,
        ),
        i,
      );
    }

    switch (type) {
      case 'LINE':
        return _EntityParseResult(
          CadLine(
            layerName: layer,
            aciColor: color,
            lineweightRaw: lw,
            x1: x1,
            y1: y1,
            x2: x2,
            y2: y2,
          ),
          i,
        );
      case 'LWPOLYLINE':
      case 'SPLINE':
        return _EntityParseResult(
          CadPolyline(
            layerName: layer,
            aciColor: color,
            lineweightRaw: lw,
            points: polyPoints,
            bulges: polyBulges,
            isClosed: (flags & 1) == 1,
          ),
          i,
        );
      case 'CIRCLE':
        return _EntityParseResult(
          CadCircle(
            layerName: layer,
            aciColor: color,
            lineweightRaw: lw,
            cx: x1,
            cy: y1,
            radius: radius,
          ),
          i,
        );
      case 'ARC':
        return _EntityParseResult(
          CadArc(
            layerName: layer,
            aciColor: color,
            lineweightRaw: lw,
            cx: x1,
            cy: y1,
            radius: radius,
            startAngleDeg: startAng,
            endAngleDeg: endAng,
          ),
          i,
        );
      case 'ELLIPSE':
        return _EntityParseResult(
          CadEllipse(
            layerName: layer,
            aciColor: color,
            lineweightRaw: lw,
            cx: x1,
            cy: y1,
            majorX: x2,
            majorY: y2,
            ratio: ratio,
            startParam: startParam,
            endParam: endParam,
          ),
          i,
        );
      case 'TEXT':
      case 'MTEXT':
        final cleanText = text
            .replaceAll(RegExp(r'\\P'), ' ')
            .replaceAll(RegExp(r'\{\\[^;]+;'), '')
            .replaceAll('}', '')
            .trim();
        return _EntityParseResult(
          CadText(
            layerName: layer,
            aciColor: color,
            lineweightRaw: lw,
            x: x1,
            y: y1,
            height: height,
            text: cleanText,
            rotationDeg: rot,
          ),
          i,
        );
      case 'INSERT':
        return _EntityParseResult(
          CadInsert(
            layerName: layer,
            aciColor: color,
            lineweightRaw: lw,
            blockName: blockName,
            x: x1,
            y: y1,
            scaleX: scaleX,
            scaleY: scaleY,
            rotationDeg: rot,
          ),
          i,
        );
      default:
        return _EntityParseResult(null, i);
    }
  }

  static Rect _computeDocumentBounds(
    List<CadEntity> entities,
    Map<String, CadBlock> blocks,
  ) {
    double minX = double.infinity, minY = double.infinity;
    double maxX = -double.infinity, maxY = -double.infinity;

    void expand(Rect r) {
      if (r.isEmpty && r.left == 0 && r.top == 0) return;
      if (r.left < minX) minX = r.left;
      if (r.top < minY) minY = r.top;
      if (r.right > maxX) maxX = r.right;
      if (r.bottom > maxY) maxY = r.bottom;
    }

    for (final e in entities) {
      if (e is CadInsert) {
        final blk = blocks[e.blockName];
        if (blk != null) {
          for (final be in blk.entities) {
            final br = be.getBounds();
            expand(Rect.fromLTRB(
              e.x + (br.left - blk.baseX) * e.scaleX,
              e.y + (br.top - blk.baseY) * e.scaleY,
              e.x + (br.right - blk.baseX) * e.scaleX,
              e.y + (br.bottom - blk.baseY) * e.scaleY,
            ));
          }
        }
      } else {
        expand(e.getBounds());
      }
    }

    if (!minX.isFinite || !minY.isFinite) {
      return const Rect.fromLTRB(0, 0, 100, 100);
    }
    return Rect.fromLTRB(minX, minY, maxX, maxY);
  }
}

class _EntityParseResult {
  final CadEntity? entity;
  final int nextIndex;
  const _EntityParseResult(this.entity, this.nextIndex);
}
