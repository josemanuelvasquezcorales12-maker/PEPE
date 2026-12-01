import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'aci_colors.dart';
import 'dimension_tool.dart';
import 'dxf_parser.dart';

class CadPainter extends CustomPainter {
  final CadDocument document;
  final Color backgroundColor;
  final Color? overrideTextColor; // Color global para todos los textos (sueltos, bloques y atributos)
  final bool showLineweights;
  final bool useCtbMode;
  final Map<int, double> ctbLineweights; // ACI -> mm
  final double lineweightScale;
  final Offset pan;
  final double zoom;

  // Acotado lineal
  final List<LinearDimension> dimensions;
  final Color dimensionColor;
  final double dimScaleFactor;
  final int dimDecimals;
  final String dimUnitSuffix;

  // Estado interactivo del acotado en curso
  final bool isDimensionMode;
  final int dimStep;
  final Offset? draftP1;
  final Offset? draftP2;
  final Offset? hoverWorldPoint;
  final SnapCandidate? activeSnap;
  final LinearDimMode activeDimMode;

  CadPainter({
    required this.document,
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
    final bgPaint = Paint()..color = backgroundColor;
    canvas.drawRect(Offset.zero & size, bgPaint);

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

    canvas.save();
    canvas.translate(pan.dx, pan.dy);
    canvas.scale(zoom, -zoom);

    for (final entity in document.entities) {
      if (!entity.bounds.overlaps(visibleWorldRect)) continue;
      _drawEntity(
        canvas,
        entity,
        visibleWorldRect: visibleWorldRect,
        parentLayer: null,
        parentAci: null,
        parentLw: null,
        accumScaleX: 1.0,
        accumScaleY: 1.0,
        depth: 0,
      );
    }

    canvas.restore();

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

  void _drawEntity(
    Canvas canvas,
    CadEntity entity, {
    required Rect visibleWorldRect,
    String? parentLayer,
    int? parentAci,
    int? parentLw,
    double accumScaleX = 1.0,
    double accumScaleY = 1.0,
    int depth = 0,
  }) {
    if (depth > 8) return;

    final effectiveLayerName =
        (entity.layerName == '0' && parentLayer != null) ? parentLayer : entity.layerName;
    final layer = document.layers[effectiveLayerName];
    if (layer != null && !layer.isVisible) return;

    int resolvedAci = entity.aciColor;
    if (resolvedAci == 256) {
      resolvedAci = layer?.aciColor ?? 7;
    } else if (resolvedAci == 0) {
      resolvedAci = parentAci ?? layer?.aciColor ?? 7;
    }

    final Color strokeColor = resolveAciColor(resolvedAci, backgroundColor);

    // Escala total acumulada (bloques y bloques anidados) para normalizar grosores y textos
    final double absBlockScale = math.max(accumScaleX.abs(), accumScaleY.abs());
    final double safeBlockScale = absBlockScale < 1e-6 ? 1.0 : absBlockScale;
    final double effectiveZoom = zoom * safeBlockScale;

    if (entity is CadText) {
      final Color finalTextColor = overrideTextColor ?? strokeColor;
      _drawText(
        canvas,
        entity,
        finalTextColor,
        accumScaleX: accumScaleX,
        accumScaleY: accumScaleY,
        effectiveZoom: effectiveZoom,
      );
      return;
    }

    // Cálculo de grosor normalizado: independiente de la escala del bloque
    double strokeWidthLocal;
    if (!showLineweights) {
      // Modo mínimo uniforme (1 px real en pantalla para todo el plano y todos los bloques)
      strokeWidthLocal = 1.0 / effectiveZoom;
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
      // Limitamos el grosor máximo en pantalla para evitar que un trazo tape detalles
      final double pixelWidth = (mm * 4.2 * lineweightScale).clamp(1.0, 12.0);
      strokeWidthLocal = pixelWidth / effectiveZoom;
    }

    final paint = Paint()
      ..color = strokeColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidthLocal
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    if (entity is CadLine) {
      canvas.drawLine(Offset(entity.x1, entity.y1), Offset(entity.x2, entity.y2), paint);
    } else if (entity is CadPolyline) {
      _drawPolyline(canvas, entity, paint);
    } else if (entity is CadCircle) {
      if (entity.radius * effectiveZoom < 0.4) return;
      canvas.drawCircle(Offset(entity.cx, entity.cy), entity.radius, paint);
    } else if (entity is CadArc) {
      if (entity.radius * effectiveZoom < 0.4) return;
      final rect = Rect.fromCircle(
        center: Offset(entity.cx, entity.cy),
        radius: entity.radius,
      );
      double sweep = entity.endAngleDeg - entity.startAngleDeg;
      if (sweep <= 0) sweep += 360.0;
      canvas.drawArc(
        rect,
        entity.startAngleDeg * math.pi / 180.0,
        sweep * math.pi / 180.0,
        false,
        paint,
      );
    } else if (entity is CadEllipse) {
      final a = math.sqrt(entity.majorX * entity.majorX + entity.majorY * entity.majorY);
      if (a * effectiveZoom < 0.4) return;
      final b = a * entity.ratio;
      final angle = math.atan2(entity.majorY, entity.majorX);
      canvas.save();
      canvas.translate(entity.cx, entity.cy);
      canvas.rotate(angle);
      canvas.drawOval(Rect.fromCenter(center: Offset.zero, width: a * 2, height: b * 2), paint);
      canvas.restore();
    } else if (entity is CadInsert) {
      final block = document.blocks[entity.blockName];
      if (block != null) {
        final double sx = entity.scaleX.abs() < 1e-6 ? 1.0 : entity.scaleX;
        final double sy = entity.scaleY.abs() < 1e-6 ? 1.0 : entity.scaleY;

        canvas.save();
        canvas.translate(entity.x, entity.y);
        canvas.rotate(entity.rotationDeg * math.pi / 180.0);
        canvas.scale(sx, sy);
        canvas.translate(-block.baseX, -block.baseY);

        for (final child in block.entities) {
          _drawEntity(
            canvas,
            child,
            visibleWorldRect: visibleWorldRect,
            parentLayer: effectiveLayerName,
            parentAci: resolvedAci,
            parentLw: entity.lineweightRaw,
            accumScaleX: accumScaleX * sx,
            accumScaleY: accumScaleY * sy,
            depth: depth + 1,
          );
        }
        canvas.restore();
      }
    }
  }

  void _drawPolyline(Canvas canvas, CadPolyline poly, Paint paint) {
    final int count = poly.vertexCount;
    if (count < 2) return;
    final path = Path()..moveTo(poly.coords[0], poly.coords[1]);

    final int segCount = poly.isClosed ? count : count - 1;
    final bulges = poly.bulges;

    for (int i = 0; i < segCount; i++) {
      final int idx1 = i * 2;
      final int idx2 = ((i + 1) % count) * 2;
      final p1x = poly.coords[idx1];
      final p1y = poly.coords[idx1 + 1];
      final p2x = poly.coords[idx2];
      final p2y = poly.coords[idx2 + 1];
      final bulge = (bulges != null && i < bulges.length) ? bulges[i] : 0.0;

      if (bulge.abs() < 1e-5) {
        path.lineTo(p2x, p2y);
      } else {
        final dx = p2x - p1x;
        final dy = p2y - p1y;
        final chord = math.sqrt(dx * dx + dy * dy);
        final theta = 4.0 * math.atan(bulge.abs());
        final radius = chord / (2.0 * math.sin(theta / 2.0));
        path.arcToPoint(
          Offset(p2x, p2y),
          radius: Radius.circular(radius),
          largeArc: bulge.abs() > 1.0,
          clockwise: bulge < 0,
        );
      }
    }

    if (poly.isClosed) path.close();
    canvas.drawPath(path, paint);
  }

  void _drawText(
    Canvas canvas,
    CadText entity,
    Color color, {
    required double accumScaleX,
    required double accumScaleY,
    required double effectiveZoom,
  }) {
    if (entity.text.isEmpty) return;
    final screenFontSize = entity.height * effectiveZoom;
    if (screenFontSize < 3.0) return;

    final double safeSx = accumScaleX.abs() < 1e-6 ? 1.0 : accumScaleX;
    final double safeSy = accumScaleY.abs() < 1e-6 ? 1.0 : accumScaleY;

    canvas.save();
    canvas.translate(entity.x, entity.y);
    canvas.rotate(entity.rotationDeg * math.pi / 180.0);
    // Cancela exactamente el zoom y la escala/espejo del bloque para que el texto sea siempre nítido y legible
    canvas.scale(1.0 / (zoom * safeSx), -1.0 / (zoom * safeSy));

    final textPainter = TextPainter(
      text: TextSpan(
        text: entity.text,
        style: TextStyle(
          color: color,
          fontSize: screenFontSize.clamp(4.0, 220.0),
          fontFamily: 'monospace',
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();

    textPainter.paint(canvas, Offset(0, -textPainter.height));
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CadPainter oldDelegate) => true;
}
