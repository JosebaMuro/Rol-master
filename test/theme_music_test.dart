import 'package:director_de_rol/music/theme_music.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  bool play({bool enabled = true, bool inGame = false, bool library = false, bool fg = true}) =>
      ThemeMusic.shouldPlay(enabled: enabled, inGame: inGame, libraryPlaying: library, foreground: fg);

  test('el hilo musical suena en los menús', () => expect(play(), isTrue));
  test('se calla al jugar una crónica', () => expect(play(inGame: true), isFalse));
  test('se calla si suena música de la biblioteca', () => expect(play(library: true), isFalse));
  test('se calla en segundo plano', () => expect(play(fg: false), isFalse));
  test('se puede desactivar en Ajustes', () => expect(play(enabled: false), isFalse));
}
