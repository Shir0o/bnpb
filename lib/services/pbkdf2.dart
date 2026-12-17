import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// Bounds accepted for PBKDF2 work factors stored alongside an envelope.
const int pbkdf2MinIterations = 10000;
const int pbkdf2MaxIterations = 2000000;

/// PBKDF2-HMAC-SHA256 (RFC 8018) returning [length] derived bytes.
Uint8List pbkdf2HmacSha256(
  String passphrase,
  List<int> salt,
  int iterations, {
  int length = 32,
}) {
  if (iterations < 1) {
    throw ArgumentError.value(iterations, 'iterations', 'must be positive');
  }
  if (length < 1) {
    throw ArgumentError.value(length, 'length', 'must be positive');
  }
  final hmac = Hmac(sha256, utf8.encode(passphrase));
  final output = <int>[];
  var blockIndex = 1;
  while (output.length < length) {
    var block = hmac.convert([
      ...salt,
      (blockIndex >> 24) & 0xff,
      (blockIndex >> 16) & 0xff,
      (blockIndex >> 8) & 0xff,
      blockIndex & 0xff,
    ]).bytes;
    final folded = List<int>.from(block);
    for (var round = 1; round < iterations; round++) {
      block = hmac.convert(block).bytes;
      for (var i = 0; i < folded.length; i++) {
        folded[i] ^= block[i];
      }
    }
    output.addAll(folded);
    blockIndex++;
  }
  return Uint8List.fromList(output.sublist(0, length));
}
