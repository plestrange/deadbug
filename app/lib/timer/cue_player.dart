import 'dart:async';

import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vibration/vibration.dart';

import 'workout_timer.dart';

/// Plays the timer's cues: a beep for each, plus spoken words if turned on,
/// unless muted.
///
/// Cues briefly lower other audio (music, podcasts) instead of stopping it,
/// and play with the screen locked.
class CuePlayer {
  CuePlayer([SharedPreferencesAsync? prefs])
    : _prefs = prefs ?? SharedPreferencesAsync();

  static const _spokenKey = 'spoken_cues';
  static const _mutedKey = 'cues_muted';

  final SharedPreferencesAsync _prefs;
  final Map<Cue, AudioPlayer> _players = {};
  final _tts = FlutterTts();
  AudioSession? _session;
  bool spoken = false;

  /// No beeps or words; the timer still runs.
  bool muted = false;
  int _playing = 0;

  /// Why the sounds couldn't be loaded, if they couldn't.
  String? problem;

  Future<void> init() async {
    spoken = await _prefs.getBool(_spokenKey) ?? false;
    muted = await _prefs.getBool(_mutedKey) ?? false;
    try {
      _session = await AudioSession.instance;
      await _session!.configure(
        const AudioSessionConfiguration(
          // Like a map app's directions: plays at media volume (system
          // sounds, used before, are often quiet or off, and silent on
          // vibrate), and other audio dips while it plays.
          androidAudioAttributes: AndroidAudioAttributes(
            usage: AndroidAudioUsage.assistanceNavigationGuidance,
            contentType: AndroidAudioContentType.sonification,
          ),
          // Lower other audio while a cue plays, then give it back.
          androidAudioFocusGainType:
              AndroidAudioFocusGainType.gainTransientMayDuck,
          androidWillPauseWhenDucked: false,
          avAudioSessionCategory: AVAudioSessionCategory.playback,
          avAudioSessionCategoryOptions:
              AVAudioSessionCategoryOptions.duckOthers,
        ),
      );
      for (final cue in Cue.values) {
        final player = AudioPlayer(handleAudioSessionActivation: false);
        await player.setAsset('assets/sounds/${cue.soundName}.wav');
        _players[cue] = player;
      }
      await _tts.awaitSpeakCompletion(true);
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
        await _tts.setAudioAttributesForNavigation();
      }
    } catch (e) {
      // No sound is better than no timer, but say so.
      problem = '$e';
      debugPrint('Cue sounds unavailable: $e');
    }
  }

  Future<void> setSpoken(bool on) async {
    spoken = on;
    await _prefs.setBool(_spokenKey, on);
  }

  Future<void> setMuted(bool on) async {
    muted = on;
    await _prefs.setBool(_mutedKey, on);
  }

  /// Play a cue, unless muted. Words are spoken after the beep, if spoken
  /// cues are on. [evenIfMuted] is for "Test sound".
  Future<void> play(Cue cue, String? words, {bool evenIfMuted = false}) async {
    final player = _players[cue];
    if (player == null || (muted && !evenIfMuted)) return;
    _playing++;
    try {
      await _session?.setActive(true);
      await player.seek(Duration.zero);
      // play() only returns once paused, so wait for the end of the sound
      // and pause it, ready for next time.
      final finished = player.processingStateStream.firstWhere(
        (state) => state == ProcessingState.completed,
      );
      unawaited(player.play());
      await finished.timeout(
        const Duration(seconds: 3),
        onTimeout: () => ProcessingState.completed,
      );
      await player.pause();
      if (spoken && words != null) await _tts.speak(words);
    } catch (e) {
      debugPrint('Cue failed: $e');
    } finally {
      _playing--;
      // Give other audio its volume back once nothing is playing.
      if (_playing == 0) unawaited(_session?.setActive(false));
    }
  }

  /// One long buzz when a round ends, two when a block does. Works with the
  /// screen locked, and even when muted.
  Future<void> buzz(Cue cue) async {
    final pattern = switch (cue) {
      Cue.roundEnd => [0, 400],
      Cue.blockEnd => [0, 400, 200, 400],
      _ => null,
    };
    if (pattern == null || kIsWeb) return;
    try {
      if (await Vibration.hasVibrator()) {
        await Vibration.vibrate(pattern: pattern);
      }
    } catch (e) {
      debugPrint('Vibration failed: $e');
    }
  }

  Future<void> dispose() async {
    for (final player in _players.values) {
      await player.dispose();
    }
    await _tts.stop();
  }
}

extension on Cue {
  String get soundName => switch (this) {
    Cue.switchSides => 'switch',
    Cue.roundEnd => 'round',
    Cue.blockEnd => 'block',
    _ => name,
  };
}
