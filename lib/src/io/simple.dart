/// The "just works" facade for v0.2.0.
library;

import 'dart:typed_data';

import 'source.dart';
import 'errors.dart';

import '../core/bytes.dart';
import 'async_io.dart';
import 'async_file.dart';
import 'options.dart';

/// Simple random-access file facade.
final class BlitFile implements BlitBatchSource {
  static Future<BlitFile> open(
    String path, {
    BlitOpenMode mode = BlitOpenMode.readExisting,
    PerformanceProfile profile = PerformanceProfile.auto,
    Durability durability = Durability.none,
  }) async {
    final options = switch (mode) {
      BlitOpenMode.readExisting => const FileOptions(
        mode: FileMode.read,
        create: false,
      ),
      BlitOpenMode.readWriteExisting => const FileOptions(
        mode: FileMode.readWrite,
        create: false,
      ),
      BlitOpenMode.openOrCreate => const FileOptions(mode: FileMode.readWrite),
      BlitOpenMode.createNew => const FileOptions(
        mode: FileMode.readWrite,
        exclusive: true,
      ),
      BlitOpenMode.replace => const FileOptions(
        mode: FileMode.write,
        truncate: true,
      ),
    };
    return BlitFile._(
      await AsyncFile.open(
        path,
        options: options.copyWith(profile: profile, durability: durability),
      ),
    );
  }

  BlitCursor cursor({int position = 0}) => BlitCursor._(this, position);
  BlitFile._(this._file);

  factory BlitFile.fromFile(AsyncFile file) => BlitFile._(file);

  final AsyncFile _file;

  String get path => _file.path;

  Future<int> get size => _file.length;

  @override
  Future<int> get length => size;

  bool get isClosed => _file.isClosed;

  int get position => _file.position;

  Future<Bytes> readAll({int? maxSize}) => _file.readToEnd(limit: maxSize);

  Future<Bytes> readAt(int offset, int length) async {
    if (length < 0) throw RangeError.value(length, 'length');
    final out = Uint8List(length);
    final n = await _file.readAt(offset, ReadBuf(out));
    return Bytes.view(out, 0, n);
  }

  @override
  Future<int> readIntoAt(int offset, Uint8List destination) =>
      _file.readAt(offset, ReadBuf(destination));

  Future<Bytes> readExactlyAt(int offset, int length) async {
    if (offset < 0) throw RangeError.value(offset, 'offset');
    final out = Uint8List(length);
    final dst = ReadBuf(out);
    while (dst.hasRemaining) {
      if (await _file.readAt(offset + dst.filled, dst) == 0) {
        throw EndOfFileException(
          'Read ${dst.filled} of $length bytes at $offset',
          path: path,
        );
      }
    }
    return Bytes.fromUint8List(out);
  }

  @override
  Future<List<int>> readIntoRanges(List<ReadIntoRange> ranges) async {
    final byBuffer = <ByteBuffer, List<Uint8List>>{};
    for (final range in ranges) {
      final dst = range.destination;
      if (dst.isNotEmpty) (byBuffer[dst.buffer] ??= []).add(dst);
    }
    for (final views in byBuffer.values) {
      if (views.length < 2) continue;
      views.sort((a, b) => a.offsetInBytes.compareTo(b.offsetInBytes));
      for (var i = 1; i < views.length; i++) {
        if (views[i].offsetInBytes <
            views[i - 1].offsetInBytes + views[i - 1].length) {
          throw ArgumentError('Overlapping batch read destinations');
        }
      }
    }
    return _file.readMany([
      for (final r in ranges) ReadRequest(r.offset, ReadBuf(r.destination)),
    ]);
  }

  @override
  Future<List<Bytes>> readRanges(List<ReadRange> ranges) async {
    final buffers = [for (final r in ranges) Uint8List(r.length)];
    final counts = await _file.readMany([
      for (var i = 0; i < ranges.length; i++)
        ReadRequest(ranges[i].offset, ReadBuf(buffers[i])),
    ]);
    return [
      for (var i = 0; i < buffers.length; i++)
        Bytes.view(buffers[i], 0, counts[i]),
    ];
  }

  Future<void> replaceContents(Uint8List bytes) async {
    await _file.truncate(0);
    await writeAllAt(0, bytes);
  }

  Future<void> write(Object data) => replaceContents(_asBytes(data));

  Future<int> writeAt(int offset, Uint8List source) =>
      _file.writeAt(offset, IoSlice(source));

  Future<void> writeAllAt(int offset, Uint8List bytes) async {
    if (offset < 0) throw RangeError.value(offset, 'offset');
    var done = 0;
    while (done < bytes.length) {
      final n = await _file.writeAt(offset + done, IoSlice(bytes, start: done));
      if (n <= 0 || n > bytes.length - done) {
        throw BlitIOException('Invalid write count $n', path: path);
      }
      done += n;
    }
  }

  Future<void> append(Object data) async {
    await _file.append(IoSlice(_asBytes(data)));
  }

  Future<void> flush() => _file.flush();

  Future<void> truncate(int newLength) => _file.truncate(newLength);

  @override
  Future<void> close() => _file.close();

  Future<void> delete() => _file.delete();
}

/// Ordered sequential operations over an independent logical file position.
final class BlitCursor {
  BlitCursor._(this._file, this._position) {
    if (_position < 0) throw RangeError.value(_position, 'position');
  }
  final BlitFile _file;
  int _position;
  int get position => _position;
  Future<void> _tail = Future.value();

  Future<T> _ordered<T>(Future<T> Function() operation) {
    final result = _tail.then((_) => operation());
    _tail = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  Future<int> readInto(Uint8List destination) => _ordered(() async {
    final n = await _file.readIntoAt(_position, destination);
    _position += n;
    return n;
  });

  Future<void> writeAll(Uint8List source) => _ordered(() async {
    var done = 0;
    while (done < source.length) {
      final n = await _file.writeAt(
        _position,
        Uint8List.sublistView(source, done),
      );
      if (n <= 0 || n > source.length - done) {
        throw BlitIOException('Invalid write count $n', path: _file.path);
      }
      done += n;
      _position += n;
    }
  });

  Future<Bytes> readToEnd({int? maxSize}) => _ordered(() async {
    final size = await _file.length;
    final remaining = _position < size ? size - _position : 0;
    if (maxSize != null && remaining > maxSize) {
      throw RangeError.range(remaining, 0, maxSize);
    }
    final bytes = await _file.readExactlyAt(_position, remaining);
    _position += remaining;
    return bytes;
  });
}

/// Simple top-level API.
final class Blit {
  const Blit();

  Future<BlitFile> open(
    String path, {
    FileOptions options = const FileOptions(mode: FileMode.readWrite),
  }) async => BlitFile._(await AsyncFile.open(path, options: options));

  Future<Bytes> read(String path, {int? maxSize}) async {
    final file = await open(
      path,
      options: const FileOptions(mode: FileMode.read, create: false),
    );
    try {
      return await file.readAll(maxSize: maxSize);
    } finally {
      await file.close();
    }
  }

  Future<void> write(String path, Object data) async {
    final file = await open(
      path,
      options: const FileOptions(mode: FileMode.write, truncate: true),
    );
    try {
      await file.write(data);
    } finally {
      await file.close();
    }
  }

  Future<void> append(String path, Object data) async {
    final file = await open(
      path,
      options: const FileOptions(mode: FileMode.readWrite),
    );
    try {
      await file.append(data);
    } finally {
      await file.close();
    }
  }

  Future<bool> exists(String path) async {
    try {
      final file = await open(
        path,
        options: const FileOptions(mode: FileMode.read, create: false),
      );
      await file.close();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> copy(String from, String to) async {
    final input = await BlitFile.open(from);
    try {
      if (from == to) return;
      final output = await BlitFile.open(to, mode: BlitOpenMode.openOrCreate);
      try {
        final length = await input.length;
        final buffer = Uint8List(length.clamp(0, 1 << 20));
        var offset = 0;
        while (offset < length) {
          final take = (length - offset).clamp(0, buffer.length);
          final n = await input.readIntoAt(
            offset,
            Uint8List.sublistView(buffer, 0, take),
          );
          if (n == 0) throw EndOfFileException('Short file copy', path: from);
          await output.writeAllAt(offset, Uint8List.sublistView(buffer, 0, n));
          offset += n;
        }
        if (await output.length != length) await output.truncate(length);
      } finally {
        await output.close();
      }
    } finally {
      await input.close();
    }
  }

  Future<void> delete(String path) async {
    final file = await open(
      path,
      options: const FileOptions(mode: FileMode.readWrite, create: false),
    );
    try {
      await file.delete();
    } finally {
      if (!file.isClosed) await file.close();
    }
  }
}

/// The default "just works" API.
const blit = Blit();

Uint8List _asBytes(Object data) {
  if (data is Bytes) return data.asUint8List();
  if (data is Uint8List) return data;
  if (data is ByteData) {
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  }
  if (data is TypedData) {
    return Uint8List.view(data.buffer, data.offsetInBytes, data.lengthInBytes);
  }
  if (data is List<int>) return Uint8List.fromList(data);
  throw ArgumentError.value(data, 'data', 'expected bytes');
}
