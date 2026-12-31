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

  test('removes share_plus and file_picker temporary copies', () async {
    final shareDir = Directory(p.join(root.path, 'share_plus'));
    await shareDir.create();
    await File(p.join(shareDir.path, 'contacts.csv')).writeAsString('x');
    final pickerDir = Directory(p.join(root.path, 'file_picker'));
    await pickerDir.create();
    await File(p.join(pickerDir.path, 'backup.json')).writeAsString('x');
    final applePickerDir =
        Directory(p.join(root.path, 'flutter_file_picker'));
    await applePickerDir.create();
    await File(p.join(applePickerDir.path, 'backup.json')).writeAsString('x');
    await File(p.join(root.path, 'other.txt')).writeAsString('keep');

    final complete = await TempArtifactCleanup.run();

    expect(complete, isTrue);
    expect(await shareDir.exists(), isFalse);
    expect(await pickerDir.exists(), isFalse);
    expect(await applePickerDir.exists(), isFalse);
    expect(await File(p.join(root.path, 'other.txt')).exists(), isTrue);
  });

  test('deletePickedFileIfCached removes picker copies only', () async {
    final pickerFile =
        File(p.join(root.path, 'file_picker', '123', 'backup.json'));
    await pickerFile.create(recursive: true);
    final unrelatedTempFile = File(p.join(root.path, 'other.txt'));
    await unrelatedTempFile.writeAsString('keep');
    final userDir = await Directory.systemTemp.createTemp('user_files');
    final userFile = File(p.join(userDir.path, 'backup.json'));
    await userFile.writeAsString('original');

    try {
      await TempArtifactCleanup.deletePickedFileIfCached(pickerFile.path);
      await TempArtifactCleanup.deletePickedFileIfCached(
        unrelatedTempFile.path,
      );
      await TempArtifactCleanup.deletePickedFileIfCached(userFile.path);

      expect(await pickerFile.exists(), isFalse);
      expect(await unrelatedTempFile.exists(), isTrue);
      expect(await userFile.exists(), isTrue);
    } finally {
      if (await userDir.exists()) await userDir.delete(recursive: true);
    }
  });
}
