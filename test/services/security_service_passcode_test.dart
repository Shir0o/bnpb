import 'dart:convert';

import 'package:bnpb/services/pbkdf2.dart';
import 'package:bnpb/services/security_service.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Map<String, String> secure;

  setUp(() {
    secure = {};
    FlutterSecureStorage.setMockInitialValues(secure);
    SharedPreferences.setMockInitialValues({});
  });

  test('lock grace period defaults to one minute and persists a selection',
      () async {
    final service = SecurityService();

    expect(await service.getLockGracePeriod(), const Duration(minutes: 1));

    await service.setLockGracePeriod(const Duration(minutes: 5));
    expect(await service.getLockGracePeriod(), const Duration(minutes: 5));

    await service.setLockGracePeriod(Duration.zero);
    expect(await service.getLockGracePeriod(), Duration.zero);
  });

  test('rejects passcodes shorter than the minimum policy', () async {
    final service = SecurityService();

    expect(() => service.setPasscode('12345'), throwsArgumentError);
    expect(await service.hasPasscode(), isFalse);
  });

  test('stores a salted PBKDF2 hash and verifies the passcode', () async {
    final service = SecurityService();
    await service.setPasscode('123456');

    final stored = secure['lock_password_hash']!;
    expect(stored, startsWith('pbkdf2-sha256\$120000\$'));
    expect(secure.containsKey('lock_password_salt'), isFalse);
    expect(await service.verifyPasscode('123456'), isTrue);
    expect(await service.verifyPasscode('654321'), isFalse);
  });

  test('verifies legacy single-round hashes and upgrades them', () async {
    final salt = List<int>.generate(32, (i) => i);
    final legacyDigest = sha256.convert([...salt, ...utf8.encode('123456')]);
    secure['lock_password_salt'] = base64Encode(salt);
    secure['lock_password_hash'] = base64Encode(legacyDigest.bytes);
    final service = SecurityService();

    expect(await service.verifyPasscode('123456'), isTrue);

    expect(secure['lock_password_hash'], startsWith('pbkdf2-sha256\$'));
    expect(secure.containsKey('lock_password_salt'), isFalse);
    expect(await service.verifyPasscode('123456'), isTrue);
  });

  test('locks out repeated failures even for the correct passcode', () async {
    secure['lock_password_hash'] = _pbkdf2Hash('123456', iterations: 10000);
    final service = SecurityService();

    for (var i = 0; i < 3; i++) {
      expect(await service.verifyPasscode('000000'), isFalse);
    }

    expect(
      await service.passcodeLockoutRemaining(),
      greaterThan(Duration.zero),
    );
    expect(secure.containsKey('lock_passcode_lockout_until'), isTrue);
    expect(await service.verifyPasscode('123456'), isFalse);
  });

  test('clears an expired lockout and allows verification', () async {
    secure['lock_password_hash'] = _pbkdf2Hash('123456', iterations: 10000);
    secure['lock_passcode_failures'] = '3';
    secure['lock_passcode_lockout_until'] = DateTime.now()
        .toUtc()
        .subtract(const Duration(seconds: 1))
        .toIso8601String();
    final service = SecurityService();

    expect(await service.verifyPasscode('123456'), isTrue);

    expect(secure.containsKey('lock_passcode_failures'), isFalse);
    expect(secure.containsKey('lock_passcode_lockout_until'), isFalse);
  });
}

String _pbkdf2Hash(String passcode, {required int iterations}) {
  final salt = List<int>.generate(16, (i) => i + 1);
  final derived = pbkdf2HmacSha256(passcode, salt, iterations);
  return 'pbkdf2-sha256\$$iterations\$${base64Encode(salt)}\$${base64Encode(derived)}';
}
