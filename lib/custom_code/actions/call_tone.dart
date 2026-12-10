// Automatic FlutterFlow imports
import '/backend/schema/structs/index.dart';
import '/flutter_flow/ff_builtin_enums.dart';
import '/backend/supabase/supabase.dart';
import '/flutter_flow/flutter_flow_theme.dart';
import '/flutter_flow/flutter_flow_util.dart';
import '/custom_code/actions/index.dart'; // Imports other custom actions
import '/flutter_flow/custom_functions.dart'; // Imports custom functions
import 'package:flutter/material.dart' hide RepeatMode;
// Begin custom action code
// DO NOT REMOVE OR MODIFY THE CODE ABOVE!

import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:io';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';

// ---------- tone generation (no internet file needed) ----------
const int _kRate = 16000;

void _addTone(List<double> out, List<double> freqs, double secs, double amp,
    {double harmonic = 0}) {
  final n = (secs * _kRate).round();
  final fade = (0.012 * _kRate).round();
  for (int i = 0; i < n; i++) {
    final t = i / _kRate;
    double v = 0;
    for (final f in freqs) {
      v += math.sin(2 * math.pi * f * t);
      if (harmonic > 0) v += harmonic * math.sin(2 * math.pi * f * 2 * t);
    }
    v = v / freqs.length * amp;
    double env = 1.0;
    if (i < fade) env = i / fade;
    if (n - i < fade) env = (n - i) / fade;
    out.add(v * env);
  }
}

void _addSilence(List<double> out, double secs) {
  final n = (secs * _kRate).round();
  for (int i = 0; i < n; i++) {
    out.add(0.0);
  }
}

Uint8List _toWav(List<double> samples) {
  final dataLen = samples.length * 2;
  final b = ByteData(44 + dataLen);
  void str(int o, String s) {
    for (int i = 0; i < s.length; i++) {
      b.setUint8(o + i, s.codeUnitAt(i));
    }
  }

  str(0, 'RIFF');
  b.setUint32(4, 36 + dataLen, Endian.little);
  str(8, 'WAVE');
  str(12, 'fmt ');
  b.setUint32(16, 16, Endian.little);
  b.setUint16(20, 1, Endian.little);
  b.setUint16(22, 1, Endian.little);
  b.setUint32(24, _kRate, Endian.little);
  b.setUint32(28, _kRate * 2, Endian.little);
  b.setUint16(32, 2, Endian.little);
  b.setUint16(34, 16, Endian.little);
  str(36, 'data');
  b.setUint32(40, dataLen, Endian.little);
  for (int i = 0; i < samples.length; i++) {
    final v = (samples[i].clamp(-1.0, 1.0) * 32767).round();
    b.setInt16(44 + i * 2, v, Endian.little);
  }
  return b.buffer.asUint8List();
}

final Map<String, Uint8List> _cache = {};

Uint8List _bytesFor(String mode) {
  return _cache.putIfAbsent(mode, () {
    final s = <double>[];
    if (mode == 'silence') {
      // Used only to unlock sound on the first tap: nothing audible.
      _addSilence(s, 0.4);
    } else if (mode == 'ringback') {
      // caller hears: 2s tone, 3s pause (classic phone ringback)
      _addTone(s, [440, 480], 2.0, 0.45);
      _addSilence(s, 3.0);
    } else {
      // callee ringtone: two melodic bursts, then a pause
      for (int k = 0; k < 2; k++) {
        _addTone(s, [880], 0.28, 0.6, harmonic: 0.3);
        _addTone(s, [1175], 0.28, 0.6, harmonic: 0.3);
        _addTone(s, [880], 0.28, 0.6, harmonic: 0.3);
        _addSilence(s, 0.18);
      }
      _addSilence(s, 1.3);
    }
    return _toWav(s);
  });
}

// ---------- engine ----------
// Web: one browser <audio> element, "unlocked" on the user's first tap so
// the phone lets it ring later without a tap (Safari/Chrome autoplay rules).
// Apps: one player that plays the tone from a small file (more reliable
// than streaming it), with a check that it really started.
class _CallToneEngine {
  static AudioPlayer? _player;
  static String? _mode; // what should be playing now
  static String? _loaded; // what the player has loaded
  static int _gen = 0;
  static Timer? _watch;

  static Future<AudioPlayer> _ensurePlayer() async {
    final p = _player ?? AudioPlayer();
    _player = p;
    return p;
  }

  static Future<void> _load(AudioPlayer p, String mode) async {
    if (_loaded == mode) return;
    final bytes = _bytesFor(mode);
    if (kIsWeb) {
      await p.setAudioSource(AudioSource.uri(
          Uri.dataFromBytes(bytes, mimeType: 'audio/wav')));
    } else {
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/schatz_$mode.wav');
      if (!await file.exists() || await file.length() != bytes.length) {
        await file.writeAsBytes(bytes, flush: true);
      }
      await p.setFilePath(file.path);
    }
    _loaded = mode;
    await p.setLoopMode(LoopMode.one);
    await p.setVolume(1.0);
  }

  static Future<void> start(String mode) async {
    final my = ++_gen;
    _mode = mode;
    try {
      final p = await _ensurePlayer();
      if (my != _gen) return;
      if (_loaded != mode) {
        try {
          await p.stop();
        } catch (_) {}
        await _load(p, mode);
        if (my != _gen) return;
        await p.seek(Duration.zero);
      }
      if (!p.playing) unawaited(p.play().catchError((_) {}));
    } catch (_) {
      // Start again from scratch next time.
      _loaded = null;
      final old = _player;
      _player = null;
      try {
        await old?.dispose();
      } catch (_) {}
    }
    // Keep it ringing: if the phone or browser stopped it (another sound,
    // call audio starting, autoplay rule), start it again.
    _watch?.cancel();
    _watch = Timer.periodic(const Duration(milliseconds: 1500), (_) {
      if (_mode == null) {
        _watch?.cancel();
        return;
      }
      final p = _player;
      if (p == null || !p.playing) {
        final m = _mode!;
        _mode = null;
        start(m);
      }
    });
  }

  static Future<void> stop() async {
    _gen++;
    _mode = null;
    _watch?.cancel();
    final p = _player;
    if (p != null) {
      try {
        await p.pause();
        await p.seek(Duration.zero);
      } catch (_) {}
    }
  }

  /// Web: get the ringtone ready when the app opens.
  static Future<void> preload() async {
    if (!kIsWeb) return;
    try {
      final p = await _ensurePlayer();
      await _load(p, 'ringtone');
    } catch (_) {}
  }

  /// Web: the first taps unlock sound for later rings (the browser only
  /// allows sound that a tap started once).
  static bool _unlocked = false;
  static void unlock() {
    if (_unlocked || !kIsWeb) return;
    final p = _player;
    if (p == null || _loaded == null) {
      preload();
      return;
    }
    _unlocked = true;
    try {
      // Already ringing: the tap itself lets it play.
      if (_mode != null) {
        p.play().catchError((_) {});
        return;
      }
      // Unlock with a silent clip, not the ringtone at volume 0: iPhone
      // ignores volume for web sound, so the old way made a short beep.
      final silent = Uri.dataFromBytes(_bytesFor('silence'),
          mimeType: 'audio/wav');
      _loaded = null;
      p.setAudioSource(AudioSource.uri(silent)).then((_) {
        if (_mode != null) return;
        p.play().catchError((_) {});
        Timer(const Duration(milliseconds: 450), () async {
          if (_mode != null) return;
          try {
            await p.pause();
            await _load(p, 'ringtone');
            await p.seek(Duration.zero);
          } catch (_) {}
        });
      }).catchError((_) {});
    } catch (_) {
      _unlocked = false;
    }
  }
}

/// Called on the user's first tap (web) so calls can ring afterwards.
void unlockCallTones() => _CallToneEngine.unlock();

/// Web: prepares the ringtone when the app opens.
Future<void> preloadCallTones() => _CallToneEngine.preload();

// mode: 'ringtone' (callee hears), 'ringback' (caller hears), 'stop'
Future callTone(String mode) async {
  if (mode == 'stop') {
    await _CallToneEngine.stop();
  } else if (mode == 'ringtone' || mode == 'ringback') {
    await _CallToneEngine.start(mode);
  }
}
// Set your action name, define your arguments and return parameter,
// and then add the boilerplate code using the `</>` button on the right!
