import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'aci_colors.dart';
import 'dimension_tool.dart';
import 'dxf_parser.dart';
import 'vector_font.dart';

/// Instantánea GPU con margen extendido (overscan) usada SOLO mientras el usuario mueve o hace zoom
class CadGpuSnapshot {
  final ui.Image image;
  final Offset pan;
  final double zoom;
  final Size viewportSize;
  final double padX;
  final double padY;
  final double pixelRatio;

  const CadGpuSnapshot({
    required this.image,
    required this.pan,
    required this.zoom,
    required this.viewportSize,
    required this.padX,
    required this.padY,
    required this.pixelRatio,
  });

  void dispose() {
    image.dispose();
  }
}

class _SolidTextItem {
  final String text;
  final double ox;
  final double oy;
  final double fontSizePx;
  final double rotationRad;
  final Color color;
  final int hAlignMode;
  final int vAlignMode;

  const _SolidTextItem({
    required this.text,
    required this.ox,
    required this.oy,
    required this.fontSizePx,
    required this.rotationRad,
    required this.color,
    required this.hAlignMode,
    required this.vAlignMode,
  });
}

/// Motor de renderizado CAD híbrido:
/// - En reposo (al soltar el dedo): vectores puros a resolución nativa + tipografía sólida nítida.
/// - En movimiento (arrastre/zoom): textura GPU a 60-120 FPS sin tirones.
class CadBatchRenderer {
  static bool _isDashedLinetype(String lt) {
    if (lt.isEmpty || lt == 'CONTINUOUS' || lt == 'BYLAYER' || lt == 'BYBLOCK') {
      return false;
    }
    return lt.contains('DASH') ||
        lt.contains('HIDDEN') ||
        lt.contains('CENTER') ||
        lt.contains('PHANTOM') ||
        lt.contains('DOT') ||
        lt.contains('ISO');
  }

  static void _addSegmentWithLinetype(
    Path path,
    double x1,
    double y1,
    double x2,
    double y2,
    bool dashed,
  ) {
    final dx = x2 - x1;
    final dy = y2 - y1;
    final dist = math.sqrt(dx * dx + dy * dy);
    if (dist < 0.35) return;

    if (!dashed || dist < 10.0) {
      path.moveTo(x1, y1);
      path.lineTo(x2, y2);
      return;
    }

    const double dashLen = 8.0;
    const double gapLen = 4.5;
    const double step = dashLen + gapLen;
    final ux = dx / dist;
    final uy = dy / dist;

    double pos = 0.0;
    while (pos < dist) {
      final end = math.min(pos + dashLen, dist);
      path.moveTo(x1 + ux * pos, y1 + uy * pos);
      path.lineTo(x1 + ux * end, y1 + uy * end);
      pos += step;
    }
  }

  static void paintDocumentToCanvas(
    Canvas canvas,
    Size size, {
    required CadDocument document,
    required Color backgroundColor,
    required Color? overrideTextColor,
    required bool showLineweights,
    required bool useCtbMode,
    required Map<int, double> ctbLineweights,
    required double lineweightScale,
    required Offset pan,
    required double zoom,
    bool useSolidText = true,
  }) {
    canvas.drawRect(Offset.zero & size, Paint()..color = backgroundColor);

    final double worldLeft = -pan.dx / zoom;
    final double worldRight = (size.width - pan.dx) / zoom;
    final double worldTop = pan.dy / zoom;
    final double worldBottom = (pan.dy - size.height) / zoom;
    final double pad = (worldRight - worldLeft).abs() * 0.12;
    final visibleWorldRect = Rect.fromLTRB(
      math.min(worldLeft, worldRight) - pad,
      math.min(worldTop, worldBottom) - pad,
      math.max(worldLeft, worldRight) + pad,
      math.max(worldTop, worldBottom) + pad,
    );

    final Map<int, Path> fillBatches = {};
    final Map<int, Color> fillColors = {};

    final Map<int, Path> geometryBatches = {};
    final Map<int, Color> batchColors = {};
    final Map<int, double> batchWidths = {};

    final Map<int, Path> textBatches = {};
    final Map<int, Color> textColors = {};
    final Map<int, double> textWidths = {};

    final List<_SolidTextItem> solidTexts = [];

    Path getFillBatch(Color color) {
      final int key = color.value;
      return fillBatches.putIfAbsent(key, () {
        fillColors[key] = color;
        return Path();
      });
    }

    Path getGeomBatch(Color color, double strokePx) {
      final int wBucket = (strokePx * 4.0).round().clamp(3, 48);
      final int key = (color.value << 6) ^ wBucket;
      return geometryBatches.putIfAbsent(key, () {
        batchColors[key] = color;
        batchWidths[key] = wBucket / 4.0;
        return Path();
      });
    }

    Path getTextBatch(Color color, double fontSizePx) {
      final double strokePx = (fontSizePx * 0.085).clamp(0.55, 1.75);
      final int wBucket = (strokePx * 8.0).round().clamp(4, 16);
      final int key = (color.value << 5) ^ wBucket;
      return textBatches.putIfAbsent(key, () {
        textColors[key] = color;
        textWidths[key] = wBucket / 8.0;
        return Path();
      });
    }

    void collectEntity(
      CadEntity entity, {
      required double m00,
      required double m01,
      required double m10,
      required double m11,
      required double tx,
      required double ty,
      required double accumScale,
      String? parentLayer,
      int? parentAci,
      int? parentTrueColor,
      int? parentLw,
      String? parentLinetype,
      int depth = 0,
    }) {
      if (depth > 8) return;

      final effectiveLayerName =
          (entity.layerName == '0' && parentLayer != null) ? parentLayer : entity.layerName;
      final layer = document.layers[effectiveLayerName];
      if (layer != null && !layer.isVisible) return;

      int? resolvedTrueColor = entity.trueColorRgb;
      int resolvedAci = entity.aciColor;
      if (resolvedTrueColor == null) {
        if (resolvedAci == 256) {
          resolvedTrueColor = layer?.trueColorRgb;
          resolvedAci = layer?.aciColor ?? 7;
        } else if (resolvedAci == 0) {
          resolvedTrueColor = parentTrueColor ?? layer?.trueColorRgb;
          resolvedAci = parentAci ?? layer?.aciColor ?? 7;
        }
      }

      final Color strokeColor = resolvedTrueColor != null
          ? Color(0xFF000000 | (resolvedTrueColor & 0xFFFFFF))
          : resolveAciColor(resolvedAci, backgroundColor);

      String resolvedLt = entity.linetype;
      if (resolvedLt == 'BYLAYER') {
        resolvedLt = layer?.linetype ?? 'CONTINUOUS';
      } else if (resolvedLt == 'BYBLOCK') {
        resolvedLt = parentLinetype ?? layer?.linetype ?? 'CONTINUOUS';
      }
      final bool dashed = _isDashedLinetype(resolvedLt);

      final double effectiveZoom = zoom * accumScale;

      double sx(double x, double y) => pan.dx + (m00 * x + m01 * y + tx) * zoom;
      double sy(double x, double y) => pan.dy - (m10 * x + m11 * y + ty) * zoom;

      if (entity is CadText) {
        final double fontSizePx = entity.height * effectiveZoom;
        if (fontSizePx < 2.6) return;
        final double ox = sx(entity.x, entity.y);
        final double oy = sy(entity.x, entity.y);
        final double estW = entity.text.length * fontSizePx + 30.0;
        if (ox + estW < -40 ||
            ox - estW > size.width + 40 ||
            oy + estW < -40 ||
            oy - estW > size.height + 40) {
          return;
        }

        final Color finalTextColor = overrideTextColor ?? strokeColor;
        final double blockRot = math.atan2(m10, m00);
        final double totalRot = blockRot + entity.rotationDeg * math.pi / 180.0;
        final double clampedSize = fontSizePx.clamp(2.6, 180.0);

        // En vista nítida (reposo), usar tipografía sólida real para textos legibles (>= 4.5 px)
        if (useSolidText && clampedSize >= 4.5 && solidTexts.length < 450) {
          solidTexts.add(
            _SolidTextItem(
              text: entity.text,
              ox: ox,
              oy: oy,
              fontSizePx: clampedSize,
              rotationRad: totalRot,
              color: finalTextColor,
              hAlignMode: entity.hAlignMode,
              vAlignMode: entity.vAlignMode,
            ),
          );
        } else {
          final path = getTextBatch(finalTextColor, clampedSize);
          CadVectorFont.addTextToPath(
            path,
            text: entity.text,
            originX: ox,
            originY: oy,
            fontSizePx: clampedSize,
            rotationRad: totalRot,
            hAlignMode: entity.hAlignMode,
            vAlignMode: entity.vAlignMode,
          );
        }
        return;
      }

      if (entity is CadSolid) {
        final int count = entity.vertexCount;
        if (count < 3) return;
        final path = getFillBatch(strokeColor);
        path.moveTo(sx(entity.coords[0], entity.coords[1]), sy(entity.coords[0], entity.coords[1]));
        for (int i = 1; i < count; i++) {
          path.lineTo(
            sx(entity.coords[i * 2], entity.coords[i * 2 + 1]),
            sy(entity.coords[i * 2], entity.coords[i * 2 + 1]),
          );
        }
        path.close();
        return;
      }

      if (entity is CadInsert) {
        final block = document.blocks[entity.blockName];
        if (block == null) return;

        final double bx = entity.scaleX.abs() < 1e-6 ? 1.0 : entity.scaleX;
        final double by = entity.scaleY.abs() < 1e-6 ? 1.0 : entity.scaleY;
        final double rad = entity.rotationDeg * math.pi / 180.0;
        final double c = math.cos(rad);
        final double s = math.sin(rad);

        final double l00 = c * bx;
        final double l01 = -s * by;
        final double l10 = s * bx;
        final double l11 = c * by;
        final double ltx = entity.x - (l00 * block.baseX + l01 * block.baseY);
        final double lty = entity.y - (l10 * block.baseX + l11 * block.baseY);

        final double nm00 = m00 * l00 + m01 * l10;
        final double nm01 = m00 * l01 + m01 * l11;
        final double nm10 = m10 * l00 + m11 * l10;
        final double nm11 = m10 * l01 + m11 * l11;
        final double ntx = m00 * ltx + m01 * lty + tx;
        final double nty = m10 * ltx + m11 * lty + ty;
        final double nScale = accumScale * math.max(bx.abs(), by.abs());

        for (final child in block.entities) {
          collectEntity(
            child,
            m00: nm00,
            m01: nm01,
            m10: nm10,
            m11: nm11,
            tx: ntx,
            ty: nty,
            accumScale: nScale,
            parentLayer: effectiveLayerName,
            parentAci: resolvedAci,
            parentTrueColor: resolvedTrueColor,
            parentLw: entity.lineweightRaw,
            parentLinetype: resolvedLt,
            depth: depth + 1,
          );
        }
        return;
      }

      double strokePx;
      if (!showLineweights) {
        strokePx = 0.85;
        if (entity is CadPolyline && entity.constWidth > 0) {
          final double gwPx = (entity.constWidth * effectiveZoom).clamp(0.85, 3.0);
          strokePx = math.max(strokePx, gwPx);
        }
      } else {
        double mm;
        if (useCtbMode) {
          mm = ctbLineweights[resolvedAci.abs()] ?? 0.20;
        } else {
          int rawLw = entity.lineweightRaw;
          if (rawLw == -1) {
            rawLw = layer?.lineweightRaw ?? -3;
          } else if (rawLw == -2) {
            rawLw = parentLw ?? layer?.lineweightRaw ?? -3;
          }
          mm = rawLw >= 0 ? (rawLw / 100.0) : 0.25;
        }
        strokePx = (mm * 4.2 * lineweightScale).clamp(0.85, 12.0);
        if (entity is CadPolyline && entity.constWidth > 0) {
          final double gwPx = (entity.constWidth * effectiveZoom).clamp(0.85, 10.0);
          strokePx = math.max(strokePx, gwPx);
        }
      }

      final path = getGeomBatch(strokeColor, strokePx);

      if (entity is CadLine) {
        _addSegmentWithLinetype(
          path,
          sx(entity.x1, entity.y1),
          sy(entity.x1, entity.y1),
          sx(entity.x2, entity.y2),
          sy(entity.x2, entity.y2),
          dashed,
        );
      } else if (entity is CadPolyline) {
        final int count = entity.vertexCount;
        if (count < 2) return;
        final int segCount = entity.isClosed ? count : count - 1;
        final bulges = entity.bulges;

        for (int i = 0; i < segCount; i++) {
          final int idx1 = i * 2;
          final int idx2 = ((i + 1) % count) * 2;
          final lx1 = entity.coords[idx1];
          final ly1 = entity.coords[idx1 + 1];
          final lx2 = entity.coords[idx2];
          final ly2 = entity.coords[idx2 + 1];
          final bulge = (bulges != null && i < bulges.length) ? bulges[i] : 0.0;

          if (bulge.abs() < 1e-5) {
            _addSegmentWithLinetype(
              path,
              sx(lx1, ly1),
              sy(lx1, ly1),
              sx(lx2, ly2),
              sy(lx2, ly2),
              dashed,
            );
          } else {
            final dx = lx2 - lx1;
            final dy = ly2 - ly1;
            final chord = math.sqrt(dx * dx + dy * dy);
            if (chord < 1e-6) continue;
            final theta = 4.0 * math.atan(bulge);
            final radius = chord / (2.0 * math.sin(theta.abs() / 2.0));
            final midX = (lx1 + lx2) / 2.0;
            final midY = (ly1 + ly2) / 2.0;
            final sagittaDist = radius * math.cos(theta / 2.0);
            final sign = bulge >= 0 ? 1.0 : -1.0;
            final cx = midX - (dy / chord) * sagittaDist * sign;
            final cy = midY + (dx / chord) * sagittaDist * sign;
            final a1 = math.atan2(ly1 - cy, lx1 - cx);
            const int steps = 8;
            path.moveTo(sx(lx1, ly1), sy(lx1, ly1));
            for (int st = 1; st <= steps; st++) {
              final ang = a1 + theta * (st / steps);
              path.lineTo(
                sx(cx + radius * math.cos(ang), cy + radius * math.sin(ang)),
                sy(cx + radius * math.cos(ang), cy + radius * math.sin(ang)),
              );
            }
          }
        }
      } else if (entity is CadCircle) {
        final double rPx = entity.radius * effectiveZoom;
        if (rPx < 0.5) return;
        final int segs = rPx < 8 ? 12 : (rPx < 30 ? 20 : 32);
        for (int i = 0; i <= segs; i++) {
          final ang = (2.0 * math.pi * i) / segs;
          final px = sx(entity.cx + entity.radius * math.cos(ang), entity.cy + entity.radius * math.sin(ang));
          final py = sy(entity.cx + entity.radius * math.cos(ang), entity.cy + entity.radius * math.sin(ang));
          if (i == 0) {
            path.moveTo(px, py);
          } else {
            path.lineTo(px, py);
          }
        }
      } else if (entity is CadArc) {
        final double rPx = entity.radius * effectiveZoom;
        if (rPx < 0.5) return;
        double sweep = entity.endAngleDeg - entity.startAngleDeg;
        if (sweep <= 0) sweep += 360.0;
        final int segs = math.max(6, ((sweep / 360.0) * (rPx < 15 ? 16 : 28)).round());
        final startRad = entity.startAngleDeg * math.pi / 180.0;
        final sweepRad = sweep * math.pi / 180.0;
        for (int i = 0; i <= segs; i++) {
          final ang = startRad + sweepRad * (i / segs);
          final px = sx(entity.cx + entity.radius * math.cos(ang), entity.cy + entity.radius * math.sin(ang));
          final py = sy(entity.cx + entity.radius * math.cos(ang), entity.cy + entity.radius * math.sin(ang));
          if (i == 0) {
            path.moveTo(px, py);
          } else {
            path.lineTo(px, py);
          }
        }
      } else if (entity is CadEllipse) {
        final a = math.sqrt(entity.majorX * entity.majorX + entity.majorY * entity.majorY);
        if (a * effectiveZoom < 0.5) return;
        final b = a * entity.ratio;
        final rot = math.atan2(entity.majorY, entity.majorX);
        final cosR = math.cos(rot);
        final sinR = math.sin(rot);
        const int segs = 24;
        for (int i = 0; i <= segs; i++) {
          final t = (2.0 * math.pi * i) / segs;
          final ex = a * math.cos(t);
          final ey = b * math.sin(t);
          final wx = entity.cx + ex * cosR - ey * sinR;
          final wy = entity.cy + ex * sinR + ey * cosR;
          if (i == 0) {
            path.moveTo(sx(wx, wy), sy(wx, wy));
          } else {
            path.lineTo(sx(wx, wy), sy(wx, wy));
          }
        }
      }
    }

    for (final entity in document.entities) {
      if (!entity.bounds.overlaps(visibleWorldRect)) continue;
      collectEntity(
        entity,
        m00: 1.0,
        m01: 0.0,
        m10: 0.0,
        m11: 1.0,
        tx: 0.0,
        ty: 0.0,
        accumScale: 1.0,
        depth: 0,
      );
    }

    // 1. Rellenos SOLID
    final fillPaint = Paint()
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    fillBatches.forEach((key, path) {
      fillPaint.color = fillColors[key]!;
      canvas.drawPath(path, fillPaint);
    });

    // 2. Geometría vectorial nítida
    final strokePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;
    geometryBatches.forEach((key, path) {
      strokePaint.color = batchColors[key]!;
      strokePaint.strokeWidth = batchWidths[key]!;
      canvas.drawPath(path, strokePaint);
    });

    // 3. Textos vectoriales (solo para textos muy pequeños o durante captura GPU)
    textBatches.forEach((key, path) {
      strokePaint.color = textColors[key]!;
      strokePaint.strokeWidth = textWidths[key]!;
      canvas.drawPath(path, strokePaint);
    });

    // 4. Textos sólidos de alta nitidez (tipografía limpia tipo visor profesional)
    for (final item in solidTexts) {
      final TextAlign align = item.hAlignMode == 1
          ? TextAlign.center
          : (item.hAlignMode == 2 ? TextAlign.right : TextAlign.left);

      final tp = TextPainter(
        text: TextSpan(
          text: item.text,
          style: TextStyle(
            color: item.color,
            fontSize: item.fontSizePx * 1.12,
            height: 1.15,
            fontWeight: FontWeight.w500,
          ),
        ),
        textAlign: align,
        textDirection: TextDirection.ltr,
      )..layout();

      double dx = 0.0;
      if (item.hAlignMode == 1) {
        dx = -tp.width / 2.0;
      } else if (item.hAlignMode == 2) {
        dx = -tp.width;
      }

      double dy;
      if (item.vAlignMode == 2) {
        dy = 0.0; // Top
      } else if (item.vAlignMode == 1) {
        dy = -tp.height / 2.0; // Middle
      } else {
        dy = -tp.height * 0.88; // Baseline / Bottom
      }

      canvas.save();
      canvas.translate(item.ox, item.oy);
      if (item.rotationRad.abs() > 1e-4) {
        canvas.rotate(-item.rotationRad);
      }
      tp.paint(canvas, Offset(dx, dy));
      canvas.restore();
    }
  }

  /// Genera la instantánea GPU extendida (35% margen) para mover/hacer zoom sin tirones
  static Future<CadGpuSnapshot?> renderSnapshot({
    required Size viewportSize,
    required double pixelRatio,
    required CadDocument document,
    required Color backgroundColor,
    required Color? overrideTextColor,
    required bool showLineweights,
    required bool useCtbMode,
    required Map<int, double> ctbLineweights,
    required double lineweightScale,
    required Offset pan,
    required double zoom,
  }) async {
    if (viewportSize.isEmpty) return null;
    final double pr = pixelRatio.clamp(1.0, 2.0);
    final double padX = viewportSize.width * 0.35;
    final double padY = viewportSize.height * 0.35;
    final Size snapSize = Size(
      viewportSize.width + padX * 2.0,
      viewportSize.height + padY * 2.0,
    );
    final int imgW = math.max(1, (snapSize.width * pr).round());
    final int imgH = math.max(1, (snapSize.height * pr).round());

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.scale(pr, pr);

    paintDocumentToCanvas(
      canvas,
      snapSize,
      document: document,
      backgroundColor: backgroundColor,
      overrideTextColor: overrideTextColor,
      showLineweights: showLineweights,
      useCtbMode: useCtbMode,
      ctbLineweights: ctbLineweights,
      lineweightScale: lineweightScale,
      pan: Offset(pan.dx + padX, pan.dy + padY),
      zoom: zoom,
      useSolidText: false, // En captura de movimiento priorizamos velocidad pura
    );

    final picture = recorder.endRecording();
    final image = await picture.toImage(imgW, imgH);
    picture.dispose();

    return CadGpuSnapshot(
      image: image,
      pan: pan,
      zoom: zoom,
      viewportSize: viewportSize,
      padX: padX,
      padY: padY,
      pixelRatio: pr,
    );
  }
}

class CadPainter extends CustomPainter {
  final CadDocument document;
  final CadGpuSnapshot? gpuSnapshot;
  final bool isInteracting;
  final Color backgroundColor;
  final Color? overrideTextColor;
  final bool showLineweights;
  final bool useCtbMode;
  final Map<int, double> ctbLineweights;
  final double lineweightScale;
  final Offset pan;
  final double zoom;

  final List<LinearDimension> dimensions;
  final Color dimensionColor;
  final double dimScaleFactor;
  final int dimDecimals;
  final String dimUnitSuffix;

  final bool isDimensionMode;
  final int dimStep;
  final Offset? draftP1;
  final Offset? draftP2;
  final Offset? hoverWorldPoint;
  final SnapCandidate? activeSnap;
  final LinearDimMode activeDimMode;

  CadPainter({
    required this.document,
    required this.gpuSnapshot,
    required this.isInteracting,
    required this.backgroundColor,
    this.overrideTextColor,
    required this.showLineweights,
    required this.useCtbMode,
    required this.ctbLineweights,
    required this.lineweightScale,
    required this.pan,
    required this.zoom,
    required this.dimensions,
    required this.dimensionColor,
    required this.dimScaleFactor,
    required this.dimDecimals,
    required this.dimUnitSuffix,
    required this.isDimensionMode,
    required this.dimStep,
    this.draftP1,
    this.draftP2,
    this.hoverWorldPoint,
    this.activeSnap,
    required this.activeDimMode,
  });

  Offset _worldToScreen(Offset w) =>
      Offset(pan.dx + w.dx * zoom, pan.dy - w.dy * zoom);

  @override
  void paint(Canvas canvas, Size size) {
    if (isInteracting && gpuSnapshot != null) {
      // MIENTRAS MUEVES O HACES ZOOM: textura GPU a 60-120 FPS sin tirones
      canvas.drawRect(Offset.zero & size, Paint()..color = backgroundColor);
      final snap = gpuSnapshot!;
      final double scaleRatio = zoom / snap.zoom;
      final double dx = pan.dx - (snap.pan.dx + snap.padX) * scaleRatio;
      final double dy = pan.dy - (snap.pan.dy + snap.padY) * scaleRatio;

      canvas.save();
      canvas.translate(dx, dy);
      canvas.scale(scaleRatio / snap.pixelRatio, scaleRatio / snap.pixelRatio);
      canvas.drawImage(
        snap.image,
        Offset.zero,
        Paint()..filterQuality = FilterQuality.low,
      );
      canvas.restore();
    } else {
      // AL SOLTAR EL DEDO: vectores puros a resolución nativa + textos sólidos nítidos
      CadBatchRenderer.paintDocumentToCanvas(
        canvas,
        size,
        document: document,
        backgroundColor: backgroundColor,
        overrideTextColor: overrideTextColor,
        showLineweights: showLineweights,
        useCtbMode: useCtbMode,
        ctbLineweights: ctbLineweights,
        lineweightScale: lineweightScale,
        pan: pan,
        zoom: zoom,
        useSolidText: true,
      );
    }

    for (final dim in dimensions) {
      _drawLinearDimension(canvas, dim, isPreview: false);
    }

    if (isDimensionMode) {
      _drawActiveDimensionGuides(canvas);
    }
  }

  void _drawLinearDimension(
    Canvas canvas,
    LinearDimension dim, {
    required bool isPreview,
  }) {
    final sP1 = _worldToScreen(dim.p1);
    final sP2 = _worldToScreen(dim.p2);
    final (wD1, wD2) = dim.dimensionLineEndpoints;
    final sD1 = _worldToScreen(wD1);
    final sD2 = _worldToScreen(wD2);

    final color = isPreview ? dimensionColor.withOpacity(0.85) : dimensionColor;

    final linePaint = Paint()
      ..color = color
      ..strokeWidth = 1.4
      ..style = PaintingStyle.stroke;

    final extPaint = Paint()
      ..color = color.withOpacity(0.75)
      ..strokeWidth = 1.0
      ..style = PaintingStyle.stroke;

    _drawExtensionLine(canvas, sP1, sD1, extPaint);
    _drawExtensionLine(canvas, sP2, sD2, extPaint);

    canvas.drawLine(sD1, sD2, linePaint);

    final dimVec = sD2 - sD1;
    final dimLenPx = dimVec.distance;
    if (dimLenPx > 4.0) {
      final dir = Offset(dimVec.dx / dimLenPx, dimVec.dy / dimLenPx);
      _drawArrowhead(canvas, sD1, dir, color);
      _drawArrowhead(canvas, sD2, Offset(-dir.dx, -dir.dy), color);
    }

    final label = dim.formatValue(
      scaleFactor: dimScaleFactor,
      decimals: dimDecimals,
      unitSuffix: dimUnitSuffix,
    );

    final textColor = overrideTextColor ?? color;
    final textPainter = TextPainter(
      text: TextSpan(
        text: label,
        style: TextStyle(
          color: textColor,
          fontSize: 13.0,
          fontWeight: FontWeight.bold,
          fontFamily: 'monospace',
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();

    final mid = Offset((sD1.dx + sD2.dx) / 2.0, (sD1.dy + sD2.dy) / 2.0);
    double angle = dimLenPx > 1e-3 ? math.atan2(dimVec.dy, dimVec.dx) : 0.0;
    if (angle > math.pi / 2 || angle < -math.pi / 2) {
      angle += math.pi;
    }

    canvas.save();
    canvas.translate(mid.dx, mid.dy);
    canvas.rotate(angle);

    final bgRect = Rect.fromCenter(
      center: Offset(0, -textPainter.height * 0.65),
      width: textPainter.width + 8,
      height: textPainter.height + 4,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(bgRect, const Radius.circular(4)),
      Paint()..color = backgroundColor.withOpacity(0.82),
    );

    textPainter.paint(
      canvas,
      Offset(-textPainter.width / 2.0, -textPainter.height * 1.15),
    );
    canvas.restore();
  }

  void _drawExtensionLine(Canvas canvas, Offset origin, Offset target, Paint paint) {
    final v = target - origin;
    final dist = v.distance;
    if (dist < 4.0) return;
    final u = Offset(v.dx / dist, v.dy / dist);
    const double gap = 4.0;
    const double overshoot = 6.0;
    final start = dist > gap ? origin + u * gap : origin;
    final end = target + u * overshoot;
    canvas.drawLine(start, end, paint);
  }

  void _drawArrowhead(Canvas canvas, Offset tip, Offset inwardDir, Color color) {
    const double arrowLen = 9.0;
    const double arrowHalfWidth = 2.6;
    final perp = Offset(-inwardDir.dy, inwardDir.dx);
    final baseCenter = tip + inwardDir * arrowLen;
    final pLeft = baseCenter + perp * arrowHalfWidth;
    final pRight = baseCenter - perp * arrowHalfWidth;

    final path = Path()
      ..moveTo(tip.dx, tip.dy)
      ..lineTo(pLeft.dx, pLeft.dy)
      ..lineTo(pRight.dx, pRight.dy)
      ..close();

    canvas.drawPath(path, Paint()..color = color..style = PaintingStyle.fill);
  }

  void _drawActiveDimensionGuides(Canvas canvas) {
    if (draftP1 != null) {
      final sp1 = _worldToScreen(draftP1!);
      canvas.drawCircle(
        sp1,
        5.0,
        Paint()..color = dimensionColor..style = PaintingStyle.fill,
      );
    }

    if (draftP2 != null) {
      final sp2 = _worldToScreen(draftP2!);
      canvas.drawCircle(
        sp2,
        5.0,
        Paint()..color = dimensionColor..style = PaintingStyle.fill,
      );
    }

    if (dimStep == 1 && draftP1 != null && hoverWorldPoint != null) {
      final previewDim = LinearDimension(
        p1: draftP1!,
        p2: hoverWorldPoint!,
        dimLinePoint: hoverWorldPoint!,
        mode: activeDimMode,
      );
      _drawLinearDimension(canvas, previewDim, isPreview: true);
    }

    if (dimStep == 2 && draftP1 != null && draftP2 != null && hoverWorldPoint != null) {
      final previewDim = LinearDimension(
        p1: draftP1!,
        p2: draftP2!,
        dimLinePoint: hoverWorldPoint!,
        mode: activeDimMode,
      );
      _drawLinearDimension(canvas, previewDim, isPreview: true);
    }

    if (hoverWorldPoint != null) {
      final sHover = _worldToScreen(hoverWorldPoint!);
      final crossPaint = Paint()
        ..color = activeSnap != null ? const Color(0xFF00E676) : dimensionColor
        ..strokeWidth = 1.4;

      canvas.drawLine(
        Offset(sHover.dx - 14, sHover.dy),
        Offset(sHover.dx + 14, sHover.dy),
        crossPaint,
      );
      canvas.drawLine(
        Offset(sHover.dx, sHover.dy - 14),
        Offset(sHover.dx, sHover.dy + 14),
        crossPaint,
      );

      if (activeSnap != null) {
        final snapPaint = Paint()
          ..color = const Color(0xFF00E676)
          ..strokeWidth = 2.0
          ..style = PaintingStyle.stroke;

        if (activeSnap!.type == SnapType.endpoint) {
          canvas.drawRect(
            Rect.fromCenter(center: sHover, width: 12, height: 12),
            snapPaint,
          );
        } else {
          final tri = Path()
            ..moveTo(sHover.dx, sHover.dy - 7)
            ..lineTo(sHover.dx - 6.5, sHover.dy + 5.5)
            ..lineTo(sHover.dx + 6.5, sHover.dy + 5.5)
            ..close();
          canvas.drawPath(tri, snapPaint);
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant CadPainter oldDelegate) => true;
}
