// Web-only TTS audio player that bypasses the `audioplayers` package.
//
// `audioplayers` converts BytesSource to a data: URI and connects it to a Web
// AudioContext with crossOrigin='anonymous'. In Chrome this prevents the
// loadeddata event from firing, causing the 30-second preparationTimeout to
// expire. Using a plain HTMLAudioElement with a blob URL avoids both the
// AudioContext suspension issue and the CORS/data-URI problem.
//
// One element is shared by every utterance. Safari on iPhone only lets an
// audio element start by itself if that same element was first started from
// inside a tap. Narration arrives from the network after the tap is over, so
// a fresh element per utterance was refused every time and the caller fell
// back to the phone's built-in voice. [installWebAudioUnlock] starts the
// shared element (with a moment of silence) inside the first tap, and every
// later utterance reuses it.
//
// Selected by the conditional import in app_tts_service.dart:
//   import 'web_audio_player_stub.dart' if (dart.library.html) 'web_audio_player.dart';

// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use
import 'dart:async';
import 'dart:html' as html;
import 'dart:typed_data';

final html.AudioElement _audio = html.AudioElement();
String? _currentBlobUrl;

/// Bumped by every play and stop, so an older call can tell it was replaced.
int _playToken = 0;

bool _unlocked = false;
bool _unlockInFlight = false;
bool _listenersInstalled = false;
final List<StreamSubscription<html.Event>> _unlockSubs = [];

/// A tenth of a second of silence as a WAV file (8 kHz, 8-bit, mono).
Uint8List _silentWav() {
  const sampleCount = 800;
  final data = ByteData(44 + sampleCount);
  void ascii(int offset, String s) {
    for (var i = 0; i < s.length; i++) {
      data.setUint8(offset + i, s.codeUnitAt(i));
    }
  }

  ascii(0, 'RIFF');
  data.setUint32(4, 36 + sampleCount, Endian.little);
  ascii(8, 'WAVE');
  ascii(12, 'fmt ');
  data.setUint32(16, 16, Endian.little); // fmt chunk size
  data.setUint16(20, 1, Endian.little); // PCM
  data.setUint16(22, 1, Endian.little); // mono
  data.setUint32(24, 8000, Endian.little); // sample rate
  data.setUint32(28, 8000, Endian.little); // byte rate
  data.setUint16(32, 1, Endian.little); // block align
  data.setUint16(34, 8, Endian.little); // bits per sample
  ascii(36, 'data');
  data.setUint32(40, sampleCount, Endian.little);
  for (var i = 0; i < sampleCount; i++) {
    data.setUint8(44 + i, 128); // 8-bit silence
  }
  return data.buffer.asUint8List();
}

void _revokeCurrentUrl() {
  if (_currentBlobUrl != null) {
    html.Url.revokeObjectUrl(_currentBlobUrl!);
    _currentBlobUrl = null;
  }
}

void _markUnlocked() {
  _unlocked = true;
  for (final sub in _unlockSubs) {
    sub.cancel();
  }
  _unlockSubs.clear();
}

/// Starts the shared audio element with silence. Must run inside a tap (or
/// key press) to count; safe to call at any other time, where the browser
/// simply refuses and a later tap tries again.
void unlockWebAudio() {
  if (_unlocked || _unlockInFlight) return;
  // Never interrupt narration that is already playing: if it plays, the
  // element is unlocked already.
  if (_currentBlobUrl != null) {
    if (!_audio.paused && !_audio.ended) {
      _markUnlocked();
      return;
    }
    _revokeCurrentUrl(); // finished or refused narration; free to reuse
  }
  _unlockInFlight = true;
  final token = _playToken;
  final url = html.Url.createObjectUrl(html.Blob([_silentWav()], 'audio/wav'));
  _audio.src = url;
  _audio.play().then((_) {
    _markUnlocked();
  }).catchError((Object _) {
    // Refused (not inside a tap) or replaced by narration before it could
    // start. Either way a later tap tries again.
  }).whenComplete(() {
    _unlockInFlight = false;
    // Leave the element alone if narration took it over in the meantime.
    if (token == _playToken) _audio.pause();
    html.Url.revokeObjectUrl(url);
  });
}

/// Listens for taps and key presses anywhere on the page and unlocks the
/// shared audio element inside the first one. Call once at start-up.
void installWebAudioUnlock() {
  if (_listenersInstalled) return;
  _listenersInstalled = true;
  void onGesture(html.Event _) => unlockWebAudio();
  for (final type in const ['touchend', 'pointerup', 'click', 'keydown']) {
    _unlockSubs.add(
      html.EventStreamProvider<html.Event>(type)
          .forTarget(html.document, useCapture: true)
          .listen(onGesture),
    );
  }
}

/// Stops any audio currently playing via [playAudioBytesOnWeb].
void stopWebAudio() {
  _playToken++;
  _audio.pause();
  _revokeCurrentUrl();
}

/// Plays [bytes] (MP3) via the shared HTML AudioElement + a blob URL.
/// Throws if the browser rejects playback (e.g. autoplay policy) so the
/// caller's catch block can fall back to device TTS.
Future<void> playAudioBytesOnWeb(
  Uint8List bytes, {
  bool awaitCompletion = false,
}) async {
  stopWebAudio();
  final token = _playToken;

  final blob = html.Blob([bytes], 'audio/mpeg');
  final url = html.Url.createObjectUrl(blob);
  _currentBlobUrl = url;
  _audio.src = url;

  try {
    await _audio.play();
    if (awaitCompletion) {
      await _audio.onEnded.first.timeout(const Duration(seconds: 120));
    }
  } on html.DomException catch (e) {
    // AbortError fires when stopWebAudio() pauses us mid-play, or when a newer
    // playAudioBytesOnWeb call preempts this one. That's intentional — swallow
    // it so the caller doesn't trigger the on-device fallback with stale text.
    if (e.name != 'AbortError') rethrow;
  } finally {
    // The URL has to outlive this call when the caller did not wait for the
    // end: the audio is still playing from it. The next play or stop frees it.
    if (awaitCompletion && token == _playToken) _revokeCurrentUrl();
  }
}
