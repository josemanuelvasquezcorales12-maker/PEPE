import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'dxf_parser.dart';

/// Modos estrictamente lineales (solo longitudes, sin ángulos ni arcos)
enum LinearDimMode {
  aligned,    // Longitud real entre P1 y P2
  horizontal, // Proyección horizontal (ΔX)
  vertical,   // Proyección vertical (ΔY)
}

enum SnapType {
  endpoint, // Punto final / vértice
  midpoint, // Punto medio
}

class SnapCandidate {
  final Offset point;
  final SnapType type;

  const SnapCandidate(this.point, this.type);
}

class LinearDimension {
  final Offset p1;
  final Offset p2;
  final Offset dimLinePoint;
  final LinearDimMode mode;

  const LinearDimension({
    required this.p1,
    required this.p2,
    required this.dimLinePoint,
    required this.mode,
  });

  /// Longitud lineal en unidades del dibujo
  double get rawLength {
    switch (mode) {
      case LinearDimMode.aligned:
        return (p2 - p1).distance;
      case LinearDimMode.horizontal:
        return (p2.dx - p1.dx).abs();
      case LinearDimMode.vertical:
        return (p2.dy - p1.dy).abs();
    }
  }

  /// Calcula los extremos de la línea de cota en coordenadas del plano CAD
  (Offset, Offset) get dimensionLineEndpoints {
    switch (mode) {
      case LinearDimMode.aligned:
        final vec = p2 - p1;
        final len = vec.distance;
        if (len < 1e-6) return (p1, p2);
        final u = Offset(vec.dx / len, vec.dy / len);
        final n = Offset(-u.dy, u.dx);
        final rel = dimLinePoint - p1;
        final offsetDist = rel.dx * n.dx + rel.dy * n.dy;
        return (p1 + n * offsetDist, p2 + n * offsetDist);

      case LinearDimMode.horizontal:
        return (
          Offset(p1.dx, dimLinePoint.dy),
          Offset(p2.dx, dimLinePoint.dy),
        );

      case LinearDimMode.vertical:
        return (
          Offset(dimLinePoint.dx, p1.dy),
          Offset(dimLinePoint.dx, p2.dy),
        );
    }
  }

  String formatValue({
    required double scaleFactor,
    required int decimals,
    required String unitSuffix,
  }) {
    final val = rawLength * scaleFactor;
    final numStr = val.toStringAsFixed(decimals);
    return unitSuffix.isEmpty ? numStr : '$numStr $unitSuffix';
  }
}

class CadSnapEngine {
  /// Extrae todos los puntos finales y puntos medios visibles del documento
  static List<SnapCandidate> extractCandidates(CadDocument doc) {
    final list = <SnapCandidate>[];

    void collectFromEntity(
      CadEntity e, {
      String? parentLayer,
      Offset offset = Offset.zero,
      double scaleX = 1.0,
      double scaleY = 1.0,
      double rotRad = 0.0,
    }) {
      final effectiveLayer =
          (e.layerName == '0' && parentLayer != null) ? parentLayer : e.layerName;
      final layer = doc.layers[effectiveLayer];
      if (layer != null && !layer.isVisible) return;

      Offset transformPt(double x, double y) {
        final sx = x * scaleX;
        final sy = y * scaleY;
        final rx = sx * math.cos(rotRad) - sy * math.sin(rotRad);
        final ry = sx * math.sin(rotRad) + sy * math.cos(rotRad);
        return Offset(offset.dx + rx, offset.dy + ry);
      }

      if (e is CadLine) {
        final a = transformPt(e.x1, e.y1);
        final b = transformPt(e.x2, e.y2);
        list.add(SnapCandidate(a, SnapType.endpoint));
        list.add(SnapCandidate(b, SnapType.endpoint));
        list.add(SnapCandidate(Offset((a.dx + b.dx) / 2, (a.dy + b.dy) / 2), SnapType.midpoint));
      } else if (e is CadPolyline) {
        if (e.points.isEmpty) return;
        final pts = e.points.map((p) => transformPt(p.dx, p.dy)).toList();
        for (int i = 0; i < pts.length; i++) {
          list.add(SnapCandidate(pts[i], SnapType.endpoint));
          if (i + 1 < pts.length) {
            final next = pts[i + 1];
            list.add(SnapCandidate(
              Offset((pts[i].dx + next.dx) / 2, (pts[i].dy + next.dy) / 2),
              SnapType.midpoint,
            ));
          }
        }
        if (e.isClosed && pts.length > 2) {
          final first = pts.first;
          final last = pts.last;
          list.add(SnapCandidate(
            Offset((first.dx + last.dx) / 2, (first.dy + last.dy) / 2),
            SnapType.midpoint,
          ));
        }
      } else if (e is CadArc) {
        final sRad = e.startAngleDeg * math.pi / 180.0;
        final eRad = e.endAngleDeg * math.pi / 180.0;
        final pStart = transformPt(
          e.cx + e.radius * math.cos(sRad),
          e.cy + e.radius * math.sin(sRad),
        );
        final pEnd = transformPt(
          e.cx + e.radius * math.cos(eRad),
          e.cy + e.radius * math.sin(eRad),
        );
        list.add(SnapCandidate(pStart, SnapType.endpoint));
        list.add(SnapCandidate(pEnd, SnapType.endpoint));
      } else if (e is CadCircle) {
        list.add(SnapCandidate(transformPt(e.cx + e.radius, e.cy), SnapType.endpoint));
        list.add(SnapCandidate(transformPt(e.cx - e.radius, e.cy), SnapType.endpoint));
        list.add(SnapCandidate(transformPt(e.cx, e.cy + e.radius), SnapType.endpoint));
        list.add(SnapCandidate(transformPt(e.cx, e.cy - e.radius), SnapType.endpoint));
      } else if (e is CadInsert) {
        final block = doc.blocks[e.blockName];
        if (block != null) {
          final rad = e.rotationDeg * math.pi / 180.0;
          for (final child in block.entities) {
            collectFromEntity(
              child,
              parentLayer: effectiveLayer,
              offset: Offset(
                e.x - (block.baseX * e.scaleX * math.cos(rad) - block.baseY * e.scaleY * math.sin(rad)),
                e.y - (block.baseX * e.scaleX * math.sin(rad) + block.baseY * e.scaleY * math.cos(rad)),
              ),
              scaleX: e.scaleX,
              scaleY: e.scaleY,
              rotRad: rad,
            );
          }
        }
      }
    }

    for (final entity in doc.entities) {
      collectFromEntity(entity);
    }

    return list;
  }

  /// Busca el punto de imán más cercano en pantalla dentro de [maxPixelRadius]
  static SnapCandidate? findNearestSnap({
    required Offset screenTouch,
    required List<SnapCandidate> candidates,
    required Offset pan,
    required double zoom,
    double maxPixelRadius = 26.0,
  }) {
    SnapCandidate? best;
    double bestDist = maxPixelRadius;

    for (final c in candidates) {
      final sx = pan.dx + c.point.dx * zoom;
      final sy = pan.dy - c.point.dy * zoom;
      final d = (Offset(sx, sy) - screenTouch).distance;
      if (d < bestDist) {
        bestDist = d;
        best = c;
      }
    }
    return best;
  }
}
