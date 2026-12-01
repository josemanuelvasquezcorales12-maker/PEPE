import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

class CadLayer {
  final String name;
  final int aciColor;
  final int? trueColorRgb; // Código DXF 420 (0xRRGGBB)
  final int lineweightRaw; // Centésimas de mm (ej. 30 = 0.30 mm), -3 = Default
  final String linetype;
  bool isVisible;

  CadLayer({
    required this.name,
    this.aciColor = 7,
    this.trueColorRgb,
    this.lineweightRaw = -3,
    this.linetype = 'CONTINUOUS',
    this.isVisible = true,
  });

  double get lineweightMm =>
      lineweightRaw >= 0 ? lineweightRaw / 100.0 : 0.25;
}

abstract class CadEntity {
  final String layerName;
  final int aciColor; // 256 = ByLayer, 0 = ByBlock
  final int? trueColorRgb; // Código DXF 420 (0xRRGGBB)
  final int lineweightRaw; // -1 = ByLayer, -2 = ByBlock, -3 = Default, >=0 = 1/100 mm
  final String linetype; // BYLAYER, BYBLOCK, CONTINUOUS, DASHED, etc.
  final Rect bounds;

  const CadEntity({
    required this.layerName,
    this.aciColor = 256,
    this.trueColorRgb,
    this.lineweightRaw = -1,
    this.linetype = 'BYLAYER',
    required this.bounds,
  });
}

class CadLine extends CadEntity {
  final double x1, y1, x2, y2;

  CadLine({
    required super.layerName,
    super.aciColor,
    super.trueColorRgb,
    super.lineweightRaw,
    super.linetype,
    required this.x1,
    required this.y1,
    required this.x2,
    required this.y2,
  }) : super(
          bounds: Rect.fromLTRB(
            math.min(x1, x2),
            math.min(y1, y2),
            math.max(x1, x2),
            math.max(y1, y2),
          ),
        );
}

class CadPolyline extends CadEntity {
  final Float64List coords; // [x0, y0, x1, y1, ...]
  final Float64List? bulges;
  final bool isClosed;
  final double constWidth; // Código DXF 43 (Global Width en AutoCAD)

  CadPolyline({
    required super.layerName,
    super.aciColor,
    super.trueColorRgb,
    super.lineweightRaw,
    super.linetype,
    required this.coords,
    this.bulges,
    this.isClosed = false,
    this.constWidth = 0.0,
  }) : super(bounds: _calcBounds(coords));

  int get vertexCount => coords.length ~/ 2;

  static Rect _calcBounds(Float64List coords) {
    if (coords.length < 2) return Rect.zero;
    double minX = coords[0], maxX = coords[0];
    double minY = coords[1], maxY = coords[1];
    for (int i = 2; i + 1 < coords.length; i += 2) {
      final x = coords[i];
      final y = coords[i + 1];
      if (x < minX) minX = x;
      if (x > maxX) maxX = x;
      if (y < minY) minY = y;
      if (y > maxY) maxY = y;
    }
    return Rect.fromLTRB(minX, minY, maxX, maxY);
  }
}

class CadSolid extends CadEntity {
  final Float64List coords; // 3 o 4 vértices en orden perimetral [x0, y0, ...]

  CadSolid({
    required super.layerName,
    super.aciColor,
    super.trueColorRgb,
    super.lineweightRaw,
    super.linetype,
    required this.coords,
  }) : super(bounds: CadPolyline._calcBounds(coords));

  int get vertexCount => coords.length ~/ 2;
}

class CadCircle extends CadEntity {
  final double cx, cy, radius;

  CadCircle({
    required super.layerName,
    super.aciColor,
    super.trueColorRgb,
    super.lineweightRaw,
    super.linetype,
    required this.cx,
    required this.cy,
    required this.radius,
  }) : super(
          bounds: Rect.fromLTRB(cx - radius, cy - radius, cx + radius, cy + radius),
        );
}

class CadArc extends CadEntity {
  final double cx, cy, radius, startAngleDeg, endAngleDeg;

  CadArc({
    required super.layerName,
    super.aciColor,
    super.trueColorRgb,
    super.lineweightRaw,
    super.linetype,
    required this.cx,
    required this.cy,
    required this.radius,
    required this.startAngleDeg,
    required this.endAngleDeg,
  }) : super(
          bounds: Rect.fromLTRB(cx - radius, cy - radius, cx + radius, cy + radius),
        );
}

class CadEllipse extends CadEntity {
  final double cx, cy, majorX, majorY, ratio, startParam, endParam;

  CadEllipse({
    required super.layerName,
    super.aciColor,
    super.trueColorRgb,
    super.lineweightRaw,
    super.linetype,
    required this.cx,
    required this.cy,
    required this.majorX,
    required this.majorY,
    required this.ratio,
    this.startParam = 0.0,
    this.endParam = math.pi * 2.0,
  }) : super(bounds: _calcBounds(cx, cy, majorX, majorY));

  static Rect _calcBounds(double cx, double cy, double majorX, double majorY) {
    final r = math.sqrt(majorX * majorX + majorY * majorY);
    return Rect.fromLTRB(cx - r, cy - r, cx + r, cy + r);
  }
}

class CadText extends CadEntity {
  final double x, y, height, rotationDeg;
  final String text;
  /// 0 = Izquierda, 1 = Centro, 2 = Derecha
  final int hAlignMode;
  /// 0 = Base/Abajo, 1 = Medio, 2 = Arriba
  final int vAlignMode;

  CadText({
    required super.layerName,
    super.aciColor,
    super.trueColorRgb,
    super.lineweightRaw,
    required this.x,
    required this.y,
    required this.height,
    required this.text,
    this.rotationDeg = 0.0,
    this.hAlignMode = 0,
    this.vAlignMode = 0,
  }) : super(
          bounds: _calcBounds(x, y, height, text),
        );

  static Rect _calcBounds(double x, double y, double height, String text) {
    final h = height > 0 ? height : 2.5;
    final span = math.max(text.length * h * 0.85, h * 3.0);
    return Rect.fromLTRB(x - span, y - span, x + span, y + span);
  }
}

class CadInsert extends CadEntity {
  final String blockName;
  final double x, y, scaleX, scaleY, rotationDeg;

  CadInsert({
    required super.layerName,
    super.aciColor,
    super.trueColorRgb,
    super.lineweightRaw,
    super.linetype,
    required this.blockName,
    required this.x,
    required this.y,
    this.scaleX = 1.0,
    this.scaleY = 1.0,
    this.rotationDeg = 0.0,
    required super.bounds,
  });
}

class CadBlock {
  final String name;
  final double baseX, baseY;
  final List<CadEntity> entities;
  final Rect localBounds;

  CadBlock({
    required this.name,
    this.baseX = 0.0,
    this.baseY = 0.0,
    required this.entities,
  }) : localBounds = _computeLocalBounds(entities);

  static Rect _computeLocalBounds(List<CadEntity> entities) {
    double minX = double.infinity, minY = double.infinity;
    double maxX = -double.infinity, maxY = -double.infinity;
    for (final e in entities) {
      final r = e.bounds;
      if (r.isEmpty && r.left == 0 && r.top == 0) continue;
      if (r.left < minX) minX = r.left;
      if (r.top < minY) minY = r.top;
      if (r.right > maxX) maxX = r.right;
      if (r.bottom > maxY) maxY = r.bottom;
    }
    if (!minX.isFinite || !minY.isFinite) {
      return const Rect.fromLTRB(-1, -1, 1, 1);
    }
    return Rect.fromLTRB(minX, minY, maxX, maxY);
  }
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

  factory CadDocument.sample() {
    final layers = <String, CadLayer>{
      'MUROS_ESTRUCTURA': CadLayer(name: 'MUROS_ESTRUCTURA', aciColor: 7, lineweightRaw: 50),
      'TUBERIA_PRINCIPAL': CadLayer(
        name: 'TUBERIA_PRINCIPAL',
        aciColor: 5,
        trueColorRgb: 0x0066FF,
        lineweightRaw: 40,
        linetype: 'DASHDOT',
      ),
      'TUBERIA_SECUNDARIA': CadLayer(name: 'TUBERIA_SECUNDARIA', aciColor: 4, lineweightRaw: 25),
      'EJES_REFERENCIA': CadLayer(name: 'EJES_REFERENCIA', aciColor: 1, lineweightRaw: 13, linetype: 'DASHED'),
      'ACCESORIOS_VALVULAS': CadLayer(name: 'ACCESORIOS_VALVULAS', aciColor: 3, lineweightRaw: 30),
      'TEXTOS_COTAS': CadLayer(name: 'TEXTOS_COTAS', aciColor: 7, lineweightRaw: 18),
    };

    final blocks = <String, CadBlock>{
      'BLOQUE_ETIQUETA_VALVULA': CadBlock(
        name: 'BLOQUE_ETIQUETA_VALVULA',
        entities: [
          CadCircle(layerName: 'ACCESORIOS_VALVULAS', cx: 0, cy: 0, radius: 0.9),
          CadText(
            layerName: 'ACCESORIOS_VALVULAS',
            x: 0.0,
            y: 1.2,
            height: 0.32,
            text: 'VC-01 (BLOQUE)',
            hAlignMode: 1,
          ),
        ],
      ),
    };

    final entities = <CadEntity>[
      CadPolyline(
        layerName: 'MUROS_ESTRUCTURA',
        coords: Float64List.fromList([0, 0, 120, 0, 120, 80, 0, 80]),
        isClosed: true,
      ),
      CadPolyline(
        layerName: 'MUROS_ESTRUCTURA',
        coords: Float64List.fromList([6, 6, 114, 6, 114, 74, 6, 74]),
        isClosed: true,
      ),
      CadLine(layerName: 'EJES_REFERENCIA', x1: -10, y1: 40, x2: 130, y2: 40),
      CadLine(layerName: 'EJES_REFERENCIA', x1: 60, y1: -10, x2: 60, y2: 90),
      CadLine(layerName: 'TUBERIA_PRINCIPAL', x1: -10, y1: 42.5, x2: 130, y2: 42.5),
      CadLine(layerName: 'TUBERIA_PRINCIPAL', x1: -10, y1: 37.5, x2: 130, y2: 37.5),
      CadLine(layerName: 'TUBERIA_SECUNDARIA', x1: 60, y1: 42.5, x2: 60, y2: 90),
      CadLine(layerName: 'TUBERIA_SECUNDARIA', x1: 63, y1: 42.5, x2: 63, y2: 90),
      CadSolid(
        layerName: 'ACCESORIOS_VALVULAS',
        coords: Float64List.fromList([32, 33, 44, 47, 44, 33, 32, 47]),
      ),
      CadInsert(
        layerName: 'ACCESORIOS_VALVULAS',
        blockName: 'BLOQUE_ETIQUETA_VALVULA',
        x: 38,
        y: 40,
        scaleX: 10.0,
        scaleY: 10.0,
        bounds: const Rect.fromLTRB(20, 20, 65, 65),
      ),
      CadArc(
        layerName: 'ACCESORIOS_VALVULAS',
        cx: 60,
        cy: 42.5,
        radius: 12,
        startAngleDeg: 0,
        endAngleDeg: 90,
      ),
      CadText(
        layerName: 'TEXTOS_COTAS',
        x: 60,
        y: 62,
        height: 4.2,
        text: 'LECTOR PARA CHAVIN - MOTOR CAMPO v11',
        hAlignMode: 1,
      ),
      CadText(
        layerName: 'TEXTOS_COTAS',
        x: 12,
        y: 22,
        height: 3.2,
        text: 'SOLO CAPAS ACTIVAS | SOLO MODELO | GPU FLUIDO',
      ),
    ];

    return CadDocument(
      fileName: 'Plano_Demo_Chavin.dwg',
      layers: layers,
      blocks: blocks,
      entities: entities,
      bounds: const Rect.fromLTRB(-15, -18, 138, 95),
    );
  }
}

/// Lector DXF por flujo (Streaming) optimizado para campo:
/// - Descarta capas apagadas/congeladas durante la lectura
/// - Filtra estrictamente Espacio Modelo (67 = 0)
/// - Corrige extrusión Z negativa (230 < 0)
class DxfParser {
  static Future<CadDocument> parseFileInBackground(
    String filePath, {
    String fileName = 'Plano.dwg',
  }) {
    return Isolate.run(() => _parseFileSyncStreaming(filePath, fileName));
  }

  static CadDocument _parseFileSyncStreaming(String filePath, String fileName) {
    final layers = <String, CadLayer>{
      '0': CadLayer(name: '0', aciColor: 7, lineweightRaw: -3),
    };
    final blocks = <String, CadBlock>{};
    final entities = <CadEntity>[];

    final raf = File(filePath).openSync(mode: FileMode.read);
    const int chunkSize = 262144; // 256 KB por bloque
    final buffer = Uint8List(chunkSize);
    final lineBytes = <int>[];

    String? pendingCodeStr;
    final state = _StreamParseState(layers: layers, blocks: blocks, entities: entities);

    void handleLine(String line) {
      if (pendingCodeStr == null) {
        pendingCodeStr = line.trim();
      } else {
        final code = int.tryParse(pendingCodeStr!);
        pendingCodeStr = null;
        if (code != null) {
          state.onPair(code, line.trim());
        }
      }
    }

    try {
      while (true) {
        final bytesRead = raf.readIntoSync(buffer);
        if (bytesRead <= 0) break;

        for (int i = 0; i < bytesRead; i++) {
          final b = buffer[i];
          if (b == 10) {
            if (lineBytes.isNotEmpty && lineBytes.last == 13) {
              lineBytes.removeLast();
            }
            handleLine(utf8.decode(lineBytes, allowMalformed: true));
            lineBytes.clear();
          } else {
            lineBytes.add(b);
          }
        }
      }
      if (lineBytes.isNotEmpty) {
        handleLine(utf8.decode(lineBytes, allowMalformed: true));
      }
      state.flushPending();
    } finally {
      raf.closeSync();
    }

    // Eliminar capas inactivas del mapa final para que el menú Capas muestre solo las activas
    layers.removeWhere((name, layer) => !layer.isVisible);

    final bounds = _computeDocumentBounds(entities, blocks);
    return CadDocument(
      fileName: fileName,
      layers: layers,
      blocks: blocks,
      entities: entities,
      bounds: bounds,
    );
  }

  static Rect _computeDocumentBounds(
    List<CadEntity> entities,
    Map<String, CadBlock> blocks,
  ) {
    final xs = <double>[];
    final ys = <double>[];

    for (final e in entities) {
      Rect r = e.bounds;
      if (e is CadInsert) {
        final blk = blocks[e.blockName];
        if (blk != null) {
          final lb = blk.localBounds;
          final xA = e.x + (lb.left - blk.baseX) * e.scaleX;
          final xB = e.x + (lb.right - blk.baseX) * e.scaleX;
          final yA = e.y + (lb.top - blk.baseY) * e.scaleY;
          final yB = e.y + (lb.bottom - blk.baseY) * e.scaleY;
          r = Rect.fromLTRB(
            math.min(xA, xB),
            math.min(yA, yB),
            math.max(xA, xB),
            math.max(yA, yB),
          );
        } else {
          r = Rect.fromLTWH(e.x, e.y, 0.1, 0.1);
        }
      }
      if (!r.left.isFinite || !r.top.isFinite || !r.right.isFinite || !r.bottom.isFinite) {
        continue;
      }
      if (r.isEmpty && r.left == 0 && r.top == 0) continue;
      xs.add(r.left);
      xs.add(r.right);
      ys.add(r.top);
      ys.add(r.bottom);
    }

    if (xs.isEmpty || ys.isEmpty) {
      return const Rect.fromLTRB(0, 0, 100, 100);
    }

    xs.sort();
    ys.sort();

    int lowIdx = 0;
    int highIdx = xs.length - 1;
    if (xs.length > 200) {
      lowIdx = (xs.length * 0.005).floor();
      highIdx = (xs.length * 0.995).ceil().clamp(lowIdx, xs.length - 1);
    }

    double minX = xs[lowIdx];
    double maxX = xs[highIdx];
    double minY = ys[lowIdx];
    double maxY = ys[highIdx];

    if ((maxX - minX).abs() < 1e-6) {
      minX = xs.first;
      maxX = xs.last;
    }
    if ((maxY - minY).abs() < 1e-6) {
      minY = ys.first;
      maxY = ys.last;
    }

    return Rect.fromLTRB(minX, minY, maxX, maxY);
  }
}

class _StreamParseState {
  final Map<String, CadLayer> layers;
  final Map<String, CadBlock> blocks;
  final List<CadEntity> entities;

  String section = '';
  bool expectingSectionName = false;

  // Capa en curso
  bool inLayer = false;
  String layerName = '0';
  int layerColor = 7;
  int? layerTrueColor;
  int layerLw = -3;
  int layerFlags = 0;
  String layerLinetype = 'CONTINUOUS';

  // Bloque en curso
  bool inBlock = false;
  String blockName = '';
  double blockBaseX = 0.0;
  double blockBaseY = 0.0;
  List<CadEntity> blockEntities = [];

  // Entidad en curso
  String entityType = '';
  bool inClassicPolyline = false;
  String entLayer = '0';
  int entColor = 256;
  int? entTrueColor;
  int entLw = -1;
  String entLinetype = 'BYLAYER';
  int entSpace = 0; // 0 = Model Space, 1 = Paper Space (Layout)
  double extrusionZ = 1.0; // Código 230: si < 0, eje X OCS está invertido
  double x1 = 0, y1 = 0, x2 = 0, y2 = 0;
  double x3 = 0, y3 = 0, x4 = 0, y4 = 0;
  bool hasSecondPoint = false;
  bool hasThirdPoint = false;
  bool hasFourthPoint = false;
  double radius = 0, startAng = 0, endAng = 360;
  double height = 2.5, rot = 0, scaleX = 1.0, scaleY = 1.0;
  double constWidth = 0.0;
  double ratio = 1.0, startParam = 0.0, endParam = math.pi * 2.0;
  int flags = 0;
  int attachmentPoint = 1;
  int hAlign = 0;
  int vAlign = 0;
  String text = '';
  String insertBlockName = '';
  final List<double> polyCoords = [];
  final List<double> polyBulges = [];
  bool hasBulges = false;
  double? pendingX;

  // Estado específico para MLEADER / MULTILEADER
  bool inMleaderLine = false;
  double mleaderTextX = 0.0, mleaderTextY = 0.0;
  bool hasMleaderTextPos = false;
  double mleaderTextHeight = 2.5;
  double mleaderTextRot = 0.0;
  String mleaderText = '';
  final List<List<double>> mleaderLines = [];
  List<double> currentMleaderLine = [];

  _StreamParseState({
    required this.layers,
    required this.blocks,
    required this.entities,
  });

  bool _isLayerInactive(String name) {
    final l = layers[name];
    return l != null && !l.isVisible;
  }

  void onPair(int code, String val) {
    if (expectingSectionName) {
      expectingSectionName = false;
      if (code == 2) {
        section = val.toUpperCase();
      }
      return;
    }

    if (code == 0) {
      final upper = val.toUpperCase();
      if (upper == 'SECTION') {
        flushPending();
        expectingSectionName = true;
        return;
      }
      if (upper == 'ENDSEC') {
        flushPending();
        section = '';
        return;
      }

      if (section == 'TABLES') {
        _finishLayer();
        if (upper == 'LAYER') {
          inLayer = true;
          layerName = '0';
          layerColor = 7;
          layerTrueColor = null;
          layerLw = -3;
          layerFlags = 0;
          layerLinetype = 'CONTINUOUS';
        }
        return;
      }

      if (section == 'BLOCKS') {
        if (upper == 'BLOCK') {
          _finishEntity();
          _finishBlock();
          inBlock = true;
          blockName = '';
          blockBaseX = 0.0;
          blockBaseY = 0.0;
          blockEntities = [];
          return;
        }
        if (upper == 'ENDBLK') {
          _finishEntity();
          _finishBlock();
          return;
        }
        if (inBlock) {
          _onEntityStart(upper);
        }
        return;
      }

      if (section == 'ENTITIES') {
        _onEntityStart(upper);
        return;
      }
      return;
    }

    if (section == 'TABLES' && inLayer) {
      switch (code) {
        case 2:
          layerName = val;
          break;
        case 6:
          layerLinetype = val.toUpperCase();
          break;
        case 62:
          layerColor = int.tryParse(val) ?? 7;
          break;
        case 420:
          layerTrueColor = int.tryParse(val);
          break;
        case 370:
          layerLw = int.tryParse(val) ?? -3;
          break;
        case 70:
          layerFlags = int.tryParse(val) ?? 0;
          break;
      }
    } else if (section == 'BLOCKS' && inBlock && entityType.isEmpty && !inClassicPolyline) {
      switch (code) {
        case 2:
          blockName = val;
          break;
        case 10:
          blockBaseX = double.tryParse(val) ?? 0.0;
          break;
        case 20:
          blockBaseY = double.tryParse(val) ?? 0.0;
          break;
      }
    } else if ((section == 'ENTITIES' || (section == 'BLOCKS' && inBlock)) &&
        (entityType.isNotEmpty || inClassicPolyline)) {
      _onEntityAttribute(code, val);
    }
  }

  void flushPending() {
    _finishLayer();
    _finishEntity();
    _finishBlock();
  }

  void _finishLayer() {
    if (!inLayer) return;
    // Capa activa = color positivo (no apagada) Y bit 1 de flags = 0 (no congelada)
    final bool active = layerColor >= 0 && (layerFlags & 1) == 0;
    layers[layerName] = CadLayer(
      name: layerName,
      aciColor: layerColor.abs(),
      trueColorRgb: layerTrueColor,
      lineweightRaw: layerLw,
      linetype: layerLinetype,
      isVisible: active,
    );
    inLayer = false;
  }

  void _finishBlock() {
    if (!inBlock) return;
    if (blockName.isNotEmpty) {
      blocks[blockName] = CadBlock(
        name: blockName,
        baseX: blockBaseX,
        baseY: blockBaseY,
        entities: blockEntities,
      );
    }
    inBlock = false;
    blockEntities = [];
  }

  void _onEntityStart(String upper) {
    if (inClassicPolyline) {
      if (upper == 'VERTEX') {
        if (pendingX != null) {
          polyCoords.add(pendingX!);
          polyCoords.add(0.0);
          polyBulges.add(0.0);
          pendingX = null;
        }
        entityType = 'VERTEX';
        return;
      } else if (upper == 'SEQEND') {
        if (pendingX != null) {
          polyCoords.add(pendingX!);
          polyCoords.add(0.0);
          polyBulges.add(0.0);
          pendingX = null;
        }
        _emitPolyline();
        inClassicPolyline = false;
        entityType = '';
        return;
      } else {
        _emitPolyline();
        inClassicPolyline = false;
      }
    }

    _finishEntity();

    if (upper == 'POLYLINE') {
      inClassicPolyline = true;
      entityType = 'POLYLINE';
      _resetEntityFields();
      return;
    }

    entityType = upper;
    _resetEntityFields();
  }

  void _resetEntityFields() {
    entLayer = '0';
    entColor = 256;
    entTrueColor = null;
    entLw = -1;
    entLinetype = 'BYLAYER';
    entSpace = 0;
    extrusionZ = 1.0;
    x1 = 0;
    y1 = 0;
    x2 = 0;
    y2 = 0;
    x3 = 0;
    y3 = 0;
    x4 = 0;
    y4 = 0;
    hasSecondPoint = false;
    hasThirdPoint = false;
    hasFourthPoint = false;
    radius = 0;
    startAng = 0;
    endAng = 360;
    height = 2.5;
    rot = 0;
    scaleX = 1.0;
    scaleY = 1.0;
    constWidth = 0.0;
    ratio = 1.0;
    startParam = 0.0;
    endParam = math.pi * 2.0;
    flags = 0;
    attachmentPoint = 1;
    hAlign = 0;
    vAlign = 0;
    text = '';
    insertBlockName = '';
    polyCoords.clear();
    polyBulges.clear();
    hasBulges = false;
    pendingX = null;

    inMleaderLine = false;
    mleaderTextX = 0.0;
    mleaderTextY = 0.0;
    hasMleaderTextPos = false;
    mleaderTextHeight = 2.5;
    mleaderTextRot = 0.0;
    mleaderText = '';
    mleaderLines.clear();
    currentMleaderLine = [];
  }

  void _onEntityAttribute(int code, String val) {
    if (inClassicPolyline && entityType == 'VERTEX') {
      if (code == 10) {
        pendingX = double.tryParse(val) ?? 0.0;
      } else if (code == 20) {
        final y = double.tryParse(val) ?? 0.0;
        polyCoords.add(pendingX ?? 0.0);
        polyCoords.add(y);
        polyBulges.add(0.0);
        pendingX = null;
      } else if (code == 42 && polyBulges.isNotEmpty) {
        final b = double.tryParse(val) ?? 0.0;
        polyBulges[polyBulges.length - 1] = b;
        if (b.abs() > 1e-5) hasBulges = true;
      }
      return;
    }

    // Manejo limpio para MLEADER / MULTILEADER (sin unir con puntos falsos en 0,0)
    if (entityType == 'MLEADER' || entityType == 'MULTILEADER') {
      switch (code) {
        case 8:
          entLayer = val;
          layers.putIfAbsent(entLayer, () => CadLayer(name: entLayer));
          break;
        case 6:
          entLinetype = val.toUpperCase();
          break;
        case 62:
          entColor = int.tryParse(val) ?? 256;
          break;
        case 67:
          entSpace = int.tryParse(val) ?? 0;
          break;
        case 420:
          entTrueColor = int.tryParse(val);
          break;
        case 370:
          entLw = int.tryParse(val) ?? -1;
          break;
        case 304:
          if (val == 'LEADER_LINE{') {
            inMleaderLine = true;
            currentMleaderLine = [];
            pendingX = null;
          } else {
            mleaderText += val;
          }
          break;
        case 305:
          if (inMleaderLine) {
            if (currentMleaderLine.length >= 4) {
              mleaderLines.add(currentMleaderLine);
            }
            currentMleaderLine = [];
            inMleaderLine = false;
            pendingX = null;
          }
          break;
        case 10:
          if (inMleaderLine) {
            pendingX = double.tryParse(val) ?? 0.0;
          }
          break;
        case 20:
          if (inMleaderLine && pendingX != null) {
            currentMleaderLine.add(pendingX!);
            currentMleaderLine.add(double.tryParse(val) ?? 0.0);
            pendingX = null;
          }
          break;
        case 12:
          mleaderTextX = double.tryParse(val) ?? 0.0;
          hasMleaderTextPos = true;
          break;
        case 22:
          mleaderTextY = double.tryParse(val) ?? 0.0;
          hasMleaderTextPos = true;
          break;
        case 41:
          final h = double.tryParse(val) ?? 0.0;
          if (h > 0) mleaderTextHeight = h;
          break;
        case 42:
          mleaderTextRot = (double.tryParse(val) ?? 0.0) * 180.0 / math.pi;
          break;
      }
      return;
    }

    switch (code) {
      case 8:
        entLayer = val;
        layers.putIfAbsent(entLayer, () => CadLayer(name: entLayer));
        break;
      case 6:
        entLinetype = val.toUpperCase();
        break;
      case 62:
        entColor = int.tryParse(val) ?? 256;
        break;
      case 67:
        entSpace = int.tryParse(val) ?? 0;
        break;
      case 230:
        extrusionZ = double.tryParse(val) ?? 1.0;
        break;
      case 420:
        entTrueColor = int.tryParse(val);
        break;
      case 370:
        entLw = int.tryParse(val) ?? -1;
        break;
      case 10:
        final v = double.tryParse(val) ?? 0.0;
        x1 = v;
        if (entityType == 'LWPOLYLINE' ||
            entityType == 'SPLINE' ||
            entityType == 'LEADER') {
          if (pendingX != null) {
            polyCoords.add(pendingX!);
            polyCoords.add(0.0);
            polyBulges.add(0.0);
          }
          pendingX = v;
        }
        break;
      case 20:
        final v = double.tryParse(val) ?? 0.0;
        y1 = v;
        if ((entityType == 'LWPOLYLINE' ||
                entityType == 'SPLINE' ||
                entityType == 'LEADER') &&
            pendingX != null) {
          polyCoords.add(pendingX!);
          polyCoords.add(v);
          polyBulges.add(0.0);
          pendingX = null;
        }
        break;
      case 42:
        if (entityType == 'LWPOLYLINE' && polyBulges.isNotEmpty) {
          final b = double.tryParse(val) ?? 0.0;
          polyBulges[polyBulges.length - 1] = b;
          if (b.abs() > 1e-5) hasBulges = true;
        } else if (entityType == 'INSERT') {
          scaleY = double.tryParse(val) ?? 1.0;
        }
        break;
      case 43:
        if (entityType == 'LWPOLYLINE') {
          constWidth = double.tryParse(val) ?? 0.0;
        }
        break;
      case 11:
        x2 = double.tryParse(val) ?? 0.0;
        hasSecondPoint = true;
        break;
      case 21:
        y2 = double.tryParse(val) ?? 0.0;
        hasSecondPoint = true;
        break;
      case 12:
        x3 = double.tryParse(val) ?? 0.0;
        hasThirdPoint = true;
        break;
      case 22:
        y3 = double.tryParse(val) ?? 0.0;
        hasThirdPoint = true;
        break;
      case 13:
        x4 = double.tryParse(val) ?? 0.0;
        hasFourthPoint = true;
        break;
      case 23:
        y4 = double.tryParse(val) ?? 0.0;
        hasFourthPoint = true;
        break;
      case 40:
        radius = double.tryParse(val) ?? 0.0;
        height = radius > 0 ? radius : 2.5;
        ratio = radius > 0 ? radius : 1.0;
        break;
      case 41:
        scaleX = double.tryParse(val) ?? 1.0;
        startParam = scaleX;
        break;
      case 50:
        startAng = double.tryParse(val) ?? 0.0;
        rot = startAng;
        break;
      case 51:
        endAng = double.tryParse(val) ?? 360.0;
        break;
      case 70:
        flags = int.tryParse(val) ?? 0;
        break;
      case 71:
        attachmentPoint = int.tryParse(val) ?? 1;
        break;
      case 72:
        hAlign = int.tryParse(val) ?? 0;
        break;
      case 73:
        vAlign = int.tryParse(val) ?? 0;
        break;
      case 1:
      case 3:
        text += val;
        break;
      case 2:
        insertBlockName = val;
        break;
    }
  }

  String _cleanCadText(String raw) {
    return raw
        .replaceAll(r'\P', '\n')
        .replaceAll(r'\~', ' ')
        .replaceAll(RegExp(r'\\[CcFfHhWwQqTtAap][^;]*;'), '')
        .replaceAll(RegExp(r'\\S([^;^#]*)[/^#]([^;]*);'), r'$1/$2')
        .replaceAll(RegExp(r'\\[LlOoKk]'), '')
        .replaceAll('{', '')
        .replaceAll('}', '')
        .replaceAll('%%c', 'Ø')
        .replaceAll('%%C', 'Ø')
        .replaceAll('%%d', '°')
        .replaceAll('%%D', '°')
        .replaceAll('%%p', '±')
        .replaceAll('%%P', '±')
        .trim();
  }

  void _addBuiltEntity(CadEntity entity) {
    // 1. En ENTITIES: descartar estrictamente todo lo que sea Paper Space (Layouts, 67 = 1)
    if (section == 'ENTITIES' && entSpace == 1) return;

    // 2. Descartar al vuelo cualquier entidad cuya capa esté apagada o congelada
    if (section == 'ENTITIES') {
      if (_isLayerInactive(entity.layerName)) return;
      entities.add(entity);
    } else if (section == 'BLOCKS' && inBlock) {
      // Dentro de bloques, la capa '0' hereda la capa del INSERT; las demás sí se filtran
      if (entity.layerName != '0' && _isLayerInactive(entity.layerName)) return;
      blockEntities.add(entity);
    }
  }

  void _emitPolyline() {
    if (polyCoords.length < 4) return;
    final bool flipX = extrusionZ < 0.0;
    final coords = Float64List(polyCoords.length);
    for (int i = 0; i + 1 < polyCoords.length; i += 2) {
      coords[i] = flipX ? -polyCoords[i] : polyCoords[i];
      coords[i + 1] = polyCoords[i + 1];
    }
    Float64List? bulgesOut;
    if (hasBulges) {
      bulgesOut = Float64List(polyBulges.length);
      for (int i = 0; i < polyBulges.length; i++) {
        bulgesOut[i] = flipX ? -polyBulges[i] : polyBulges[i];
      }
    }
    _addBuiltEntity(
      CadPolyline(
        layerName: entLayer,
        aciColor: entColor,
        trueColorRgb: entTrueColor,
        lineweightRaw: entLw,
        linetype: entLinetype,
        coords: coords,
        bulges: bulgesOut,
        isClosed: (flags & 1) == 1,
        constWidth: constWidth,
      ),
    );
  }

  void _finishEntity() {
    if (entityType.isEmpty) return;

    // Descarte temprano si es Layout (Paper Space) o capa apagada en ENTITIES
    if (section == 'ENTITIES') {
      if (entSpace == 1 || _isLayerInactive(entLayer)) {
        entityType = '';
        return;
      }
    }

    final double xSign = extrusionZ < 0.0 ? -1.0 : 1.0;

    switch (entityType) {
      case 'LINE':
        // LINE usa coordenadas WCS (no afectadas por 230)
        _addBuiltEntity(
          CadLine(
            layerName: entLayer,
            aciColor: entColor,
            trueColorRgb: entTrueColor,
            lineweightRaw: entLw,
            linetype: entLinetype,
            x1: x1,
            y1: y1,
            x2: x2,
            y2: y2,
          ),
        );
        break;
      case 'LWPOLYLINE':
      case 'SPLINE':
      case 'LEADER':
        _emitPolyline();
        break;
      case 'SOLID':
      case '3DFACE':
        if (hasThirdPoint) {
          final List<double> pts;
          if (hasFourthPoint && entityType == 'SOLID') {
            pts = [x1 * xSign, y1, x2 * xSign, y2, x4 * xSign, y4, x3 * xSign, y3];
          } else if (hasFourthPoint) {
            pts = [x1, y1, x2, y2, x3, y3, x4, y4];
          } else {
            pts = [x1 * xSign, y1, x2 * xSign, y2, x3 * xSign, y3];
          }
          _addBuiltEntity(
            CadSolid(
              layerName: entLayer,
              aciColor: entColor,
              trueColorRgb: entTrueColor,
              lineweightRaw: entLw,
              linetype: entLinetype,
              coords: Float64List.fromList(pts),
            ),
          );
        }
        break;
      case 'CIRCLE':
        if (radius > 0) {
          _addBuiltEntity(
            CadCircle(
              layerName: entLayer,
              aciColor: entColor,
              trueColorRgb: entTrueColor,
              lineweightRaw: entLw,
              linetype: entLinetype,
              cx: x1 * xSign,
              cy: y1,
              radius: radius,
            ),
          );
        }
        break;
      case 'ARC':
        if (radius > 0) {
          double sA = startAng;
          double eA = endAng;
          if (extrusionZ < 0.0) {
            sA = 180.0 - endAng;
            eA = 180.0 - startAng;
          }
          _addBuiltEntity(
            CadArc(
              layerName: entLayer,
              aciColor: entColor,
              trueColorRgb: entTrueColor,
              lineweightRaw: entLw,
              linetype: entLinetype,
              cx: x1 * xSign,
              cy: y1,
              radius: radius,
              startAngleDeg: sA,
              endAngleDeg: eA,
            ),
          );
        }
        break;
      case 'ELLIPSE':
        _addBuiltEntity(
          CadEllipse(
            layerName: entLayer,
            aciColor: entColor,
            trueColorRgb: entTrueColor,
            lineweightRaw: entLw,
            linetype: entLinetype,
            cx: x1,
            cy: y1,
            majorX: x2,
            majorY: y2,
            ratio: ratio,
            startParam: startParam,
            endParam: endParam,
          ),
        );
        break;
      case 'TEXT':
      case 'MTEXT':
      case 'ATTRIB':
        if (entityType == 'ATTRIB' && (flags & 1) != 0) break;
        final cleanText = _cleanCadText(text);
        if (cleanText.isNotEmpty) {
          int hMode = 0;
          int vMode = 0;
          double tx = entityType == 'MTEXT' ? x1 : x1 * xSign;
          double ty = y1;
          double finalRot = rot;

          if (entityType == 'MTEXT') {
            final ap = attachmentPoint.clamp(1, 9);
            hMode = (ap - 1) % 3;
            final row = (ap - 1) ~/ 3;
            vMode = row == 0 ? 2 : (row == 1 ? 1 : 0);
            if (hasSecondPoint && (x2 != 0 || y2 != 0)) {
              finalRot = math.atan2(y2, x2) * 180.0 / math.pi;
            }
          } else {
            final bool useAlignPt = (hAlign != 0 || vAlign != 0) && hasSecondPoint;
            if (useAlignPt) {
              tx = x2 * xSign;
              ty = y2;
            }
            if (hAlign == 1 || hAlign == 4) {
              hMode = 1;
            } else if (hAlign == 2) {
              hMode = 2;
            }
            if (vAlign == 2 || hAlign == 4) {
              vMode = 1;
            } else if (vAlign == 3) {
              vMode = 2;
            }
          }

          _addBuiltEntity(
            CadText(
              layerName: entLayer,
              aciColor: entColor,
              trueColorRgb: entTrueColor,
              lineweightRaw: entLw,
              x: tx,
              y: ty,
              height: height,
              text: cleanText,
              rotationDeg: finalRot,
              hAlignMode: hMode,
              vAlignMode: vMode,
            ),
          );
        }
        break;
      case 'MLEADER':
      case 'MULTILEADER':
        if (currentMleaderLine.length >= 4) {
          mleaderLines.add(currentMleaderLine);
        }
        for (final line in mleaderLines) {
          if (line.length >= 4) {
            _addBuiltEntity(
              CadPolyline(
                layerName: entLayer,
                aciColor: entColor,
                trueColorRgb: entTrueColor,
                lineweightRaw: entLw,
                linetype: entLinetype,
                coords: Float64List.fromList(line),
                isClosed: false,
              ),
            );
          }
        }
        final cleanMl = _cleanCadText(mleaderText);
        if (cleanMl.isNotEmpty && hasMleaderTextPos) {
          _addBuiltEntity(
            CadText(
              layerName: entLayer,
              aciColor: entColor,
              trueColorRgb: entTrueColor,
              lineweightRaw: entLw,
              x: mleaderTextX,
              y: mleaderTextY,
              height: mleaderTextHeight,
              text: cleanMl,
              rotationDeg: mleaderTextRot,
              hAlignMode: 0,
              vAlignMode: 1,
            ),
          );
        }
        break;
      case 'INSERT':
        if (insertBlockName.isNotEmpty) {
          final double ix = x1 * xSign;
          final double iy = y1;
          final double sx = extrusionZ < 0.0 ? -scaleX : scaleX;
          final double sy = scaleY;
          final double iRot = extrusionZ < 0.0 ? -rot : rot;

          final blk = blocks[insertBlockName];
          Rect insertBounds = Rect.fromLTWH(ix - 1, iy - 1, 2, 2);
          if (blk != null) {
            final lb = blk.localBounds;
            final maxScale = math.max(sx.abs(), sy.abs());
            final maxR = math.max(
                  math.max((lb.left - blk.baseX).abs(), (lb.right - blk.baseX).abs()),
                  math.max((lb.top - blk.baseY).abs(), (lb.bottom - blk.baseY).abs()),
                ) *
                maxScale;
            insertBounds = Rect.fromLTRB(ix - maxR, iy - maxR, ix + maxR, iy + maxR);
          }
          _addBuiltEntity(
            CadInsert(
              layerName: entLayer,
              aciColor: entColor,
              trueColorRgb: entTrueColor,
              lineweightRaw: entLw,
              linetype: entLinetype,
              blockName: insertBlockName,
              x: ix,
              y: iy,
              scaleX: sx,
              scaleY: sy,
              rotationDeg: iRot,
              bounds: insertBounds,
            ),
          );
        }
        break;
      case 'DIMENSION':
      case 'ACAD_TABLE':
        if (insertBlockName.isNotEmpty && blocks.containsKey(insertBlockName)) {
          final blk = blocks[insertBlockName]!;
          _addBuiltEntity(
            CadInsert(
              layerName: entLayer,
              aciColor: entColor,
              trueColorRgb: entTrueColor,
              lineweightRaw: entLw,
              linetype: entLinetype,
              blockName: insertBlockName,
              x: entityType == 'ACAD_TABLE' ? x1 : 0.0,
              y: entityType == 'ACAD_TABLE' ? y1 : 0.0,
              scaleX: 1.0,
              scaleY: 1.0,
              rotationDeg: 0.0,
              bounds: entityType == 'ACAD_TABLE'
                  ? blk.localBounds.shift(Offset(x1, y1))
                  : blk.localBounds,
            ),
          );
        }
        break;
    }

    entityType = '';
  }
}
