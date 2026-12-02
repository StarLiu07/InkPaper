import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/widgets/cognitive_map_terrain.dart';

void main() {
  test('density contours follow an elongated group and narrow towards its core',
      () {
    final terrain = CognitiveMapTerrain.build(
      const [
        Offset(40, 100),
        Offset(58, 100),
        Offset(74, 104),
        Offset(90, 106),
        Offset(105, 111),
      ],
      40,
    )!;
    final outer = terrain.bands.first;
    final core = terrain.bands.last;

    expect(
      outer.getBounds().width,
      greaterThan(outer.getBounds().height * 1.5),
    );
    expect(outer.getBounds().contains(core.getBounds().center), isTrue);
    expect(outer.getBounds().width, greaterThan(core.getBounds().width));
    expect(outer.contains(const Offset(75, 105)), isTrue);
    expect(outer.contains(const Offset(75, 155)), isFalse);
  });

  test('distant groups stay separate and empty input creates no contours', () {
    final terrain = CognitiveMapTerrain.build(
      const [Offset(10, 10), Offset(150, 10)],
      35,
    )!;
    expect(terrain.bands.first.computeMetrics(), hasLength(2));
    expect(terrain.bands.first.contains(const Offset(80, 10)), isFalse);
    expect(CognitiveMapTerrain.build(const [], 35), isNull);
  });
}
