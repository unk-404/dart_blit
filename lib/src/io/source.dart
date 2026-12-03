import 'dart:typed_data';

import '../core/bytes.dart';

/// A positional source. Positive-length requests may return short at EOF.
abstract interface class BlitReadSource {
  Future<int> get length;
  Future<int> readIntoAt(int offset, Uint8List destination);
  Future<void> close();
}

final class ReadRange {
  const ReadRange(this.offset, this.length);
  final int offset;
  final int length;
}

final class ReadIntoRange {
  const ReadIntoRange(this.offset, this.destination);
  final int offset;
  final Uint8List destination;
}

abstract interface class BlitBatchSource implements BlitReadSource {
  Future<List<Bytes>> readRanges(List<ReadRange> ranges);
  Future<List<int>> readIntoRanges(List<ReadIntoRange> ranges);
}
