// The color wheel's geometry / hit-testing (pure) and the widget's drag
// handling: a press on the ring changes only the hue, a press in the square
// only saturation/value.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:madedit2/settings/color_wheel.dart';

void main() {
  test('geometry: ring / square hit-testing and angle → hue', () {
    final g = ColorWheelGeometry(200);
    final c = g.center;
    expect(g.regionAt(c), WheelRegion.square);
    // On the ring band, at 3 o'clock → hue 0; 6 o'clock (screen down) → 90.
    final onRing = c + Offset(g.outerRadius - g.ringWidth / 2, 0);
    expect(g.regionAt(onRing), WheelRegion.ring);
    expect(g.hueAt(onRing), closeTo(0, 1e-6));
    expect(g.hueAt(c + Offset(0, g.outerRadius - 5)), closeTo(90, 1e-6));
    expect(g.hueAt(c + Offset(-(g.outerRadius - 5), 0)), closeTo(180, 1e-6));
    // Outside everything.
    expect(g.regionAt(const Offset(-50, -50)), WheelRegion.none);
    // Square corners: top-left = white (s 0, v 1), bottom-right = full hue
    // dark (s 1, v 0); a point past the square clamps.
    final sq = g.square;
    expect(g.svAt(sq.topLeft), (0.0, 1.0));
    expect(g.svAt(sq.bottomRight), (1.0, 0.0));
    expect(g.svAt(sq.topLeft - const Offset(30, 30)), (0.0, 1.0));
    // Markers land where the hit-test reads them back.
    final m = g.squareMarker(0.25, 0.75);
    final (s, v) = g.svAt(m);
    expect(s, closeTo(0.25, 1e-9));
    expect(v, closeTo(0.75, 1e-9));
    expect(g.hueAt(g.ringMarker(210)), closeTo(210, 1e-6));
  });

  testWidgets('dragging: the ring changes only hue, the square only saturation / value', (tester) async {
    var color = const HSVColor.fromAHSV(1, 30, 0.5, 0.5);
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: StatefulBuilder(
            builder: (ctx, setState) => ColorWheel(
              color: color,
              size: 200,
              onChanged: (c) => setState(() => color = c),
            ),
          ),
        ),
      ),
    );
    final g = ColorWheelGeometry(200);
    final origin = tester.getTopLeft(find.byType(ColorWheel));

    // Press on the ring at 6 o'clock → hue 90, S/V untouched.
    await tester.tapAt(origin + g.ringMarker(90));
    await tester.pump();
    expect(color.hue, closeTo(90, 1e-6));
    expect(color.saturation, closeTo(0.5, 1e-9));
    expect(color.value, closeTo(0.5, 1e-9));

    // Press in the square at (s 1, v 1) = the pure hue → hue unchanged.
    await tester.tapAt(origin + g.squareMarker(1, 1));
    await tester.pump();
    expect(color.hue, closeTo(90, 1e-6));
    expect(color.saturation, closeTo(1, 1e-6));
    expect(color.value, closeTo(1, 1e-6));

    // A drag that starts in the square and leaves it keeps tracking S/V
    // (clamped), never switching to the ring.
    final gesture = await tester.startGesture(origin + g.squareMarker(0.5, 0.5));
    await tester.pump();
    await gesture.moveTo(origin + g.ringMarker(0)); // far right, on the ring
    await tester.pump();
    await gesture.up();
    await tester.pump();
    expect(color.hue, closeTo(90, 1e-6), reason: 'still the square control');
    expect(color.saturation, closeTo(1, 1e-6));
  });
}
