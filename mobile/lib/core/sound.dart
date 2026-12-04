import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/services.dart';

AudioPlayer? _player;

/// A two tone siren that is heard over the kitchen: the system click is silent on many phones.
Future<void> ring() async {
  HapticFeedback.vibrate().catchError((Object _) {});
  try {
    final player = _player ??= AudioPlayer();
    await player.stop();
    await player.play(AssetSource('alert.wav'));
  } catch (_) {
    await SystemSound.play(SystemSoundType.alert);
  }
}
