import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';

/// The audio type of narration [bytes], read from the first bytes of the
/// file. The backend sends MP3; WAV is recognised in case a provider changes.
String narrationMimeType(Uint8List bytes) {
  final isWav = bytes.length >= 4 &&
      bytes[0] == 0x52 && // R
      bytes[1] == 0x49 && // I
      bytes[2] == 0x46 && // F
      bytes[3] == 0x46; // F
  return isWav ? 'audio/wav' : 'audio/mpeg';
}

/// A source for narration held in memory that says what kind of audio it is.
///
/// On iPhone the audio library writes the bytes to a temporary file that has
/// no extension. Without a stated type the system player cannot tell what the
/// file is and refuses it, and every caller then fell back to the phone's
/// built-in voice.
BytesSource narrationBytesSource(Uint8List bytes) =>
    BytesSource(bytes, mimeType: narrationMimeType(bytes));
