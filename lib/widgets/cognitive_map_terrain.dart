import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

/// Density contours for a single theme. Paths stay in scene coordinates so
/// the canvas can reuse them while the user pans and zooms.
class CognitiveMapTerrain {
  const CognitiveMapTerrain._(this.bounds, this.bands);

  final Rect bounds;
  final List<Path> bands;

  static CognitiveMapTerrain? build(List<Offset> points, double radius) {
    if (points.isEmpty) {
      return null;
    }
    const step = 7.0;
    var left = points.first.dx;
    var right = left;
    var top = points.first.dy;
    var bottom = top;
    for (final point in points) {
      left = math.min(left, point.dx);
      right = math.max(right, point.dx);
      top = math.min(top, point.dy);
      bottom = math.max(bottom, point.dy);
    }
    final margin = radius + step;
    final origin = Offset(left - margin, top - margin);
    final columns = ((right - left + 2 * margin) / step).ceil() + 1;
    final rows = ((bottom - top + 2 * margin) / step).ceil() + 1;
    final grid = Float32List(columns * rows);

    // Collapse nearby samples before spreading density, so thousands of
    // notes in one spot cost the same as one weighted sample.
    final weights = <int, int>{};
    for (final point in points) {
      final x = ((point.dx - origin.dx) / step).round();
      final y = ((point.dy - origin.dy) / step).round();
      final index = y * columns + x;
      weights.update(index, (count) => count + 1, ifAbsent: () => 1);
    }
    final reach = (radius / step).ceil();
    final radiusSquared = math.pow(radius / step, 2).toDouble();
    var peak = 0.0;
    for (final sample in weights.entries) {
      final x = sample.key % columns;
      final y = sample.key ~/ columns;
      for (var row = math.max(1, y - reach);
          row <= math.min(rows - 2, y + reach);
          row++) {
        final dy = row - y;
        for (var col = math.max(1, x - reach);
            col <= math.min(columns - 2, x + reach);
            col++) {
          final dx = col - x;
          final influence = 1 - (dx * dx + dy * dy) / radiusSquared;
          if (influence <= 0) {
            continue;
          }
          final index = row * columns + col;
          grid[index] += sample.value * influence * influence;
          peak = math.max(peak, grid[index]);
        }
      }
    }

    final contours = _ContourGrid(grid, columns, rows, origin, step);
    return CognitiveMapTerrain._(
      Rect.fromLTWH(
        origin.dx,
        origin.dy,
        (columns - 1) * step,
        (rows - 1) * step,
      ),
      [
        for (final level in [0.10, 0.27, 0.48, 0.69])
          contours.pathAt(peak * level),
      ],
    );
  }
}

class _ContourGrid {
  const _ContourGrid(
    this.values,
    this.columns,
    this.rows,
    this.origin,
    this.step,
  );

  final Float32List values;
  final int columns;
  final int rows;
  final Offset origin;
  final double step;

  Path pathAt(double level) {
    final neighbors = <int, List<int>>{};
    void join(int a, int b) {
      (neighbors[a] ??= []).add(b);
      (neighbors[b] ??= []).add(a);
    }

    // Marching squares. An edge ID encodes its first sample and orientation,
    // so neighbors share the same vertex even when crossing at a fraction.
    for (var y = 0; y < rows - 1; y++) {
      for (var x = 0; x < columns - 1; x++) {
        final i = y * columns + x;
        final a = values[i] >= level;
        final b = values[i + 1] >= level;
        final c = values[i + columns + 1] >= level;
        final d = values[i + columns] >= level;
        if (a == b && b == c && c == d) {
          continue;
        }
        final top = 2 * i;
        final right = 2 * (i + 1) + 1;
        final bottom = 2 * (i + columns);
        final left = 2 * i + 1;
        if (a != b && b != c && c != d && d != a) {
          final center = (values[i] +
                  values[i + 1] +
                  values[i + columns + 1] +
                  values[i + columns]) /
              4;
          if ((center >= level) == a) {
            join(top, right);
            join(bottom, left);
          } else {
            join(top, left);
            join(bottom, right);
          }
          continue;
        }
        final edges = [
          if (a != b) top,
          if (b != c) right,
          if (c != d) bottom,
          if (d != a) left,
        ];
        join(edges[0], edges[1]);
      }
    }

    final path = Path()..fillType = PathFillType.evenOdd;
    final visited = <int>{};
    for (final start in neighbors.keys) {
      if (visited.contains(start)) {
        continue;
      }
      final loop = <Offset>[];
      var edge = start;
      int? previous;
      while (visited.add(edge)) {
        loop.add(_edgeOffset(edge, level));
        final links = neighbors[edge]!;
        final next = links.first == previous ? links.last : links.first;
        previous = edge;
        edge = next;
      }
      if (edge == start && loop.length >= 3) {
        final begin = (loop.last + loop.first) / 2;
        path.moveTo(begin.dx, begin.dy);
        for (var i = 0; i < loop.length; i++) {
          final point = loop[i];
          final midpoint = (point + loop[(i + 1) % loop.length]) / 2;
          path.quadraticBezierTo(point.dx, point.dy, midpoint.dx, midpoint.dy);
        }
        path.close();
      }
    }
    return path;
  }

  Offset _edgeOffset(int edge, double level) {
    final i = edge ~/ 2;
    final vertical = edge.isOdd;
    final end = i + (vertical ? columns : 1);
    final fraction = (level - values[i]) / (values[end] - values[i]);
    final x = i % columns + (vertical ? 0.0 : fraction);
    final y = i ~/ columns + (vertical ? fraction : 0.0);
    return origin + Offset(x * step, y * step);
  }
}
