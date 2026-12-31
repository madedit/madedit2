// KeyEvent -> KeyChord. Covers the case where a keyboard/remapper delivers a
// Control chord as a bare ASCII control character with no modifier state (seen
// on macOS with a Windows keyboard: Ctrl+X arrived as 0x18 with every modifier
// flag false, producing an invisible chord that matched nothing).

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:madedit2/editor/keybinding/chord_from_event.dart';

KeyDownEvent down(
  LogicalKeyboardKey key,
  PhysicalKeyboardKey phys, {
  String? character,
}) => KeyDownEvent(
  physicalKey: phys,
  logicalKey: key,
  character: character,
  timeStamp: Duration.zero,
);

void main() {
  // chordFromKeyEvent reads HardwareKeyboard.instance (ServicesBinding).
  TestWidgetsFlutterBinding.ensureInitialized();

  test('control character (no modifier state) -> ctrl+letter', () {
    expect(
      chordFromKeyEvent(
        down(
          LogicalKeyboardKey.keyX,
          PhysicalKeyboardKey.keyX,
          character: String.fromCharCode(0x18),
        ),
      )?.canonical,
      'ctrl+x',
    );
    expect(
      chordFromKeyEvent(
        down(
          LogicalKeyboardKey.keyA,
          PhysicalKeyboardKey.keyA,
          character: String.fromCharCode(0x01),
        ),
      )?.canonical,
      'ctrl+a',
    );
  });

  test('raw modifiers fill in when HardwareKeyboard knows nothing', () {
    // Karabiner-style delivery: NSEvent carries the flags, no separate modifier
    // key events, so HardwareKeyboard stays empty (flutter#178609).
    RawModifiers.debugSet(meta: true);
    expect(
      chordFromKeyEvent(
        down(LogicalKeyboardKey.keyX, PhysicalKeyboardKey.keyX, character: 'x'),
      )?.canonical,
      'meta+x',
    );
    RawModifiers.debugSet(alt: true, shift: true);
    expect(
      chordFromKeyEvent(
        down(LogicalKeyboardKey.arrowRight, PhysicalKeyboardKey.arrowRight),
      )?.canonical,
      'alt+shift+right',
    );
    // A control character now arrives with real modifiers, so the control-code
    // reconstruction must not fire and mangle it.
    RawModifiers.debugSet(ctrl: true);
    expect(
      chordFromKeyEvent(
        down(
          LogicalKeyboardKey.keyX,
          PhysicalKeyboardKey.keyX,
          character: String.fromCharCode(0x18),
        ),
      )?.canonical,
      'ctrl+x',
    );
    RawModifiers.debugSet(); // reset for the other tests
  });

  test('plain letters unaffected', () {
    expect(
      chordFromKeyEvent(
        down(LogicalKeyboardKey.keyX, PhysicalKeyboardKey.keyX, character: 'x'),
      )?.canonical,
      'x',
    );
  });

  test('named keys win over the character (Enter carries 0x0A)', () {
    expect(
      chordFromKeyEvent(
        down(
          LogicalKeyboardKey.enter,
          PhysicalKeyboardKey.enter,
          character: String.fromCharCode(0x0a),
        ),
      )?.canonical,
      'enter',
    );
  });
}
