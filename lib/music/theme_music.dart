import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';

import '../core/settings.dart';
import 'music_service.dart';

/// Hilo musical de la app: la canción de `assets/tema/` suena en bucle por
/// los menús y se calla mientras se juega una crónica, mientras suena música
/// de la biblioteca o con la app en segundo plano.
class ThemeMusic {
  ThemeMusic(this.settings, this.music) {
    settings.addListener(_update);
    music.addListener(_update);
  }

  static const asset = 'tema/hilo_musical.mp3';

  final AppSettings settings;
  final MusicService music;
  final _player = AudioPlayer(playerId: 'hilo_musical');

  int _games = 0;
  bool _foreground = true;
  bool _started = false;
  bool _sounding = false;

  /// Decide si debe sonar el hilo musical.
  static bool shouldPlay({
    required bool enabled,
    required bool inGame,
    required bool libraryPlaying,
    required bool foreground,
  }) =>
      enabled && !inGame && !libraryPlaying && foreground;

  bool get _wanted => shouldPlay(
        enabled: settings.themeMusic,
        inGame: _games > 0,
        libraryPlaying: music.playing,
        foreground: _foreground,
      );

  double get _volume => settings.musicVolume * 0.7;

  Future<void> start() async {
    try {
      await _player.setReleaseMode(ReleaseMode.loop);
      await _player.setSource(AssetSource(asset));
      _started = true;
      await _update();
    } catch (e) {
      debugPrint('No se pudo cargar el hilo musical: $e');
    }
  }

  /// Al abrir una partida se silencia; al salir vuelve a sonar.
  void enterGame() {
    _games++;
    _update();
  }

  void leaveGame() {
    if (_games > 0) _games--;
    _update();
  }

  void setForeground(bool v) {
    _foreground = v;
    _update();
  }

  Future<void> _update() async {
    if (!_started) return;
    try {
      if (_wanted) {
        await _player.setVolume(_volume);
        if (!_sounding) {
          _sounding = true;
          await _player.resume();
        }
      } else if (_sounding) {
        _sounding = false;
        await _player.pause();
      }
    } catch (e) {
      debugPrint('Hilo musical: $e');
    }
  }

  Future<void> dispose() async {
    settings.removeListener(_update);
    music.removeListener(_update);
    await _player.dispose();
  }
}
