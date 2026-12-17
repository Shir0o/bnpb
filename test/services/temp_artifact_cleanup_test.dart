import 'dart:io';

import 'package:bnpb/services/temp_artifact_cleanup.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  _FakePathProvider(this.tempPath);
  final String tempPath;

  @override
  Future<String?> getTemporaryPath() async => tempPath;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('temp_cleanup_test');
    PathProviderPlatform.instance = _FakePathProvider(root.path);
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  test('removes export and sync artifacts but keeps unrelated files', () async {
    final exportDir = Directory(p.join(root.path, 'bnpb_export_123_ab'));
    await exportDir.create(recursive: true);
    await File(p.join(exportDir.path, 'contacts_export.enc'))
        .writeAsString('x');
    await File(p.join(root.path, 'contacts_export_1.csv')).writeAsString('x');
    final syncDir = Directory(p.join(root.path, 'google_sync'));
    await syncDir.create();
    await File(p.join(syncDir.path, 'a_data.json')).writeAsString('x');
    await File(p.join(root.path, 'other.txt')).writeAsString('keep');

    final complete = await TempArtifactCleanup.run();

    expect(complete, isTrue);
    expect(await exportDir.exists(), isFalse);
    expect(await File(p.join(root.path, 'contacts_export_1.csv')).exists(),
        isFalse);
    expect(await syncDir.exists(), isFalse);
    expect(await File(p.join(root.path, 'other.txt')).exists(), isTrue);
  });
}
