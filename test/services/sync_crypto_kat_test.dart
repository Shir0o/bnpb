import 'dart:typed_data';

import 'package:bnpb/services/sync_crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointycastle/key_derivators/api.dart' show Argon2Parameters;
import 'package:pointycastle/key_derivators/argon2.dart';

Uint8List _hex(String s) => hexDecode(s.replaceAll(RegExp(r'\s'), ''));
Uint8List _fill(int length, int byte) =>
    Uint8List(length)..fillRange(0, length, byte);

void main() {
  test('Argon2id matches the RFC 9106 test vector', () {
    final generator = Argon2BytesGenerator()
      ..init(
        Argon2Parameters(
          Argon2Parameters.ARGON2_id,
          _fill(16, 0x02),
          desiredKeyLength: 32,
          secret: _fill(8, 0x03),
          additional: _fill(12, 0x04),
          iterations: 3,
          memory: 32,
          lanes: 4,
          version: Argon2Parameters.ARGON2_VERSION_13,
        ),
      );
    expect(
      hexEncode(generator.process(_fill(32, 0x01))),
      '0d640df58d78766c08c037a34a8b53c9d01ef0452d75b65eb52520e96b01e659',
    );
  });

  test('AES-256-GCM test case 14', () {
    final sealed = aes256GcmSeal(
      key: Uint8List(32),
      nonce: Uint8List(12),
      plaintext: Uint8List(16),
      aad: Uint8List(0),
    );
    expect(
      hexEncode(sealed),
      'cea7403d4d606b6e074ec5d3baf39d18d0d1c8a799996bf0265b98b5d48ab919',
    );
  });

  test('AES-256-GCM test case 16', () {
    final sealed = aes256GcmSeal(
      key: _hex(
        'feffe9928665731c6d6a8f9467308308feffe9928665731c6d6a8f9467308308',
      ),
      nonce: _hex('cafebabefacedbaddecaf888'),
      plaintext: _hex(
        'd9313225f88406e5a55909c5aff5269a86a7a9531534f7da2e4c303d8a318a721c3c0c95956809532fcf0e2449a6b525b16aedf5aa0de657ba637b39',
      ),
      aad: _hex('feedfacedeadbeeffeedfacedeadbeefabaddad2'),
    );
    expect(
      hexEncode(sealed),
      '522dc1f099567d07f47f37a32a84427d643a8cdcbfe5c0c97598a2bd2555d1aa8cb08e48590dbb3da7b08b1056828838c5f61e6393ba7a0abcc9f662'
      '76fc6ece0f4e1768cddf8853bb2d551b',
    );
  });
}
