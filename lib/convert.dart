/// Common contracts for binary codecs. Each call processes an independent unit.
library;

import 'dart:typed_data';

abstract interface class ByteCodecOperations {
  Uint8List encode(Uint8List input);
  Uint8List decode(
    Uint8List input, {
    int? expectedLength,
    int? maxOutputLength,
  });
  int encodeInto(Uint8List input, Uint8List output);
  int decodeInto(Uint8List input, Uint8List output, {int? expectedLength});
}

/// A shareable configuration. A session owns its scratch space in one isolate.
abstract interface class ByteCodec implements ByteCodecOperations {
  ByteCodecSession openSession();
}

abstract interface class ByteCodecSession implements ByteCodecOperations {
  void close();
}

/// Stateless implementations may also act as sessions.
mixin StatelessByteCodec on Object implements ByteCodec, ByteCodecSession {
  @override
  ByteCodecSession openSession() => this;
  @override
  void close() {}
}

/// Resolves the strictest output bound before allocating or decoding.
int? decodeLimit(int? expectedLength, int? maxOutputLength) {
  if (expectedLength != null && expectedLength < 0) {
    throw RangeError.value(expectedLength, 'expectedLength');
  }
  if (maxOutputLength != null && maxOutputLength < 0) {
    throw RangeError.value(maxOutputLength, 'maxOutputLength');
  }
  if (expectedLength != null &&
      maxOutputLength != null &&
      expectedLength > maxOutputLength) {
    throw RangeError.range(
      expectedLength,
      0,
      maxOutputLength,
      'expectedLength',
    );
  }
  return expectedLength ?? maxOutputLength;
}

int checkDecodedLength(int written, int? expectedLength) {
  if (expectedLength != null && written != expectedLength) {
    throw FormatException(
      'Expected $expectedLength decompressed bytes, decoded $written',
    );
  }
  return written;
}

int copyCodecOutput(Uint8List bytes, Uint8List destination) {
  if (bytes.length > destination.length) {
    throw RangeError.range(
      bytes.length,
      0,
      destination.length,
      'output length',
    );
  }
  destination.setRange(0, bytes.length, bytes);
  return bytes.length;
}
