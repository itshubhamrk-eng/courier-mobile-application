import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'widgets/scanner_page.dart';

/// Plays a tone for a scan result.
abstract interface class ScanTones {
  void play({required bool ok});
}

/// Scan result sounds, so staff hear without looking whether a scan was taken:
/// a short bright beep when it is accepted, a low double buzz when it is not.
/// Each scanning screen calls this where it decides the result, for camera and
/// typed (or scanner gun) entry alike. A vibration goes with each tone.
abstract final class ScanSound {
  /// Replaced in tests by a recorder (test/flutter_test_config.dart).
  static ScanTones tones = _AssetTones();

  static void ok() => _play(true);

  static void error() => _play(false);

  static void play({required bool ok}) => _play(ok);

  /// No sound while the scan is still being looked up ([ScanFeedback.pending]).
  static void of(ScanFeedback f) {
    if (f.pending) return;
    _play(f.ok);
  }

  static void _play(bool ok) {
    unawaited(ok ? HapticFeedback.mediumImpact() : HapticFeedback.vibrate());
    tones.play(ok: ok);
  }
}

class _AssetTones implements ScanTones {
  AudioPlayer? _ok;
  AudioPlayer? _error;

  AudioPlayer _player(String asset) {
    final p = AudioPlayer()..setReleaseMode(ReleaseMode.stop);
    // A short notification-type sound: no audio focus, so music or a call is not paused.
    unawaited(
      p
          .setAudioContext(
            AudioContext(
              android: const AudioContextAndroid(
                contentType: AndroidContentType.sonification,
                usageType: AndroidUsageType.assistanceSonification,
                audioFocus: AndroidAudioFocus.none,
              ),
              iOS: AudioContextIOS(category: AVAudioSessionCategory.ambient),
            ),
          )
          .then((_) => p.setSource(AssetSource(asset)))
          .catchError((Object e) => debugPrint('scan sound $asset: $e')),
    );
    return p;
  }

  @override
  void play({required bool ok}) {
    try {
      final p = ok ? (_ok ??= _player('sounds/scan_ok.wav')) : (_error ??= _player('sounds/scan_error.wav'));
      unawaited(p.stop().then((_) => p.resume()).catchError((Object e) => debugPrint('scan sound: $e')));
    } catch (e) {
      debugPrint('scan sound: $e');
    }
  }
}
