import 'dart:ffi';

import 'package:blit/blit_native.dart';
import 'package:blit/unsafe.dart';
import 'package:test/test.dart';

void main() {
  test('BlitAllocator is lazy', () {
    final allocator = BlitAllocator();
    try {
      expect(allocator.residentBytes, 0);
      final address = allocator.alloc(5);
      expect(allocator.pageCount, 1);
      expect(allocator.residentBytes, 64 * 1024);
      allocator.free(address);
    } finally {
      allocator.dispose();
    }
  });
  test('BlitAllocator size classes and free list', () {
    final allocator = BlitAllocator();
    try {
      final a = allocator.alloc(5);
      final b = allocator.alloc(5);
      expect(a, isNot(b));
      final view = Pointer<Uint8>.fromAddress(a).asTypedList(5);
      view.setAll(0, [1, 2, 3, 4, 5]);
      allocator.free(a);
      final c = allocator.alloc(5);
      expect(c, a);
      Pointer<Uint8>.fromAddress(c).asTypedList(5).setAll(0, [9, 8, 7, 6, 5]);
      expect(Pointer<Uint8>.fromAddress(c).asTypedList(5), [9, 8, 7, 6, 5]);
      allocator.free(b);
      allocator.free(c);
    } finally {
      allocator.dispose();
    }
  });

  test(
    'interleaved non-full pages are reused before adding resident pages',
    () {
      final allocator = BlitAllocator();
      try {
        final addresses = List.generate(40, (_) => allocator.alloc(8192));
        final pages = allocator.pageCount;
        for (var i = 0; i < addresses.length; i += 2) {
          allocator.free(addresses[i]);
        }
        final replacements = List.generate(20, (_) => allocator.alloc(8192));
        expect(allocator.pageCount, pages);
        expect(
          {
            ...replacements,
            for (var i = 1; i < addresses.length; i += 2) addresses[i],
          }.length,
          40,
        );
      } finally {
        allocator.dispose();
      }
    },
  );
  test('BlitAllocator large fallback', () {
    final allocator = BlitAllocator();
    try {
      final address = allocator.alloc(1 << 17);
      expect(address, isNot(0));
      allocator.free(address);
    } finally {
      allocator.dispose();
    }
  });

  test('opt-in UnsafeBytes allocWith/freeWith', () {
    final allocator = BlitAllocator();
    try {
      final bytes = UnsafeBytes.allocWith(allocator, 64);
      bytes.view(4).setAll(0, [1, 2, 3, 4]);
      expect(bytes.view(4), [1, 2, 3, 4]);
      expect(allocator.pageCount, 1);
      bytes.freeWith(allocator);
      expect(allocator.pageCount, 1);
    } finally {
      allocator.dispose();
    }
  });
  test('DartAllocator baseline', () {
    final allocator = DartAllocator();
    final value = allocator.alloc(8);
    value[0] = 1;
    expect(value.length, 8);
    allocator.free(value);
  });
}
