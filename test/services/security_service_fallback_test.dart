import 'dart:collection';
import 'dart:io';

import 'package:bnpb/services/security_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  _FakePathProvider(this.root);
  final String root;

  @override
  Future<String?> getApplicationSupportPath() async => p.join(root, 'support');
}

class _ControlledSecureMap extends MapBase<String, String> {
  _ControlledSecureMap(this._inner);

  final Map<String, String> _inner;
  bool failReads = false;
  bool failWrites = false;

  @override
  String? operator [](Object? key) {
    if (failReads) throw PlatformException(code: 'unavailable');
    return _inner[key];
  }

  @override
  void operator []=(String key, String value) {
    if (failWrites) throw PlatformException(code: 'unavailable');
    _inner[key] = value;
  }

  @override
  void clear() => _inner.clear();

  @override
  Iterable<String> get keys => _inner.keys;

  @override
  String? remove(Object? key) => _inner.remove(key);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late _ControlledSecureMap secure;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('security_fallback_test');
    await Directory(p.join(root.path, 'support')).create(recursive: true);
    PathProviderPlatform.instance = _FakePathProvider(root.path);
    secure = _ControlledSecureMap({});
    FlutterSecureStorage.setMockInitialValues(secure);
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  test(
      'writes a restricted fallback key when secure storage fails and '
      'migrates it back once secure storage recovers', () async {
    secure.failWrites = true;
    final service = SecurityService();

    final key = await service.obtainDatabaseKey();

    expect(secure.containsKey('db_encryption_key'), isFalse);
    final fallback = File(p.join(root.path, 'support', '.db_key'));
    expect(await fallback.exists(), isTrue);
    expect(await fallback.readAsString(), key);
    if (!Platform.isWindows) {
      expect(await fallback.stat().then((s) => s.mode & 0x1FF), 0x180);
    }

    secure.failWrites = false;
    final recovered = await service.obtainDatabaseKey();

    expect(recovered, key);
    expect(secure['db_encryption_key'], key);
    expect(await fallback.exists(), isFalse);
  });

  test('restricts permissions on an existing fallback key', () async {
    secure.failWrites = true;
    final fallback = File(p.join(root.path, 'support', '.db_key'));
    await fallback.writeAsString('legacy-key');
    if (!Platform.isWindows) {
      await Process.run('chmod', ['644', fallback.path]);
    }

    final key = await SecurityService().obtainDatabaseKey();

    expect(key, 'legacy-key');
    if (!Platform.isWindows) {
      expect(await fallback.stat().then((s) => s.mode & 0x1FF), 0x180);
    }
  });
}
