import 'dart:typed_data';

import 'package:bnpb/services/sync_crypto.dart';
import 'package:bnpb/services/sync_folder.dart';
import 'package:bnpb/services/sync_key_file.dart';
import 'package:crypto/crypto.dart';

/// Runs crypto inline and counts the calls, so tests can assert crypto goes
/// through the injectable (isolate) runner.
class RecordingCryptoRunner {
  int calls = 0;

  Future<T> call<T>(T Function() computation) async {
    calls++;
    return computation();
  }
}

/// A fast stand-in for Argon2id in tests that aren't about the KDF itself.
Uint8List fakeKdf(Uint8List secret, Uint8List salt, SyncKdfParams params) =>
    Uint8List.fromList(
      sha256.convert([
        ...secret,
        ...salt,
        params.memoryKiB & 0xff,
        params.iterations,
        params.parallelism,
      ]).bytes,
    );

/// Counts calls of [countingKdf]. Only meaningful with an inline runner.
int countingKdfCalls = 0;

Uint8List countingKdf(Uint8List secret, Uint8List salt, SyncKdfParams p) {
  countingKdfCalls++;
  return fakeKdf(secret, salt, p);
}

/// The cheapest Argon2id cost the key-file reader accepts.
const minKdfParams = SyncKdfParams(
  memoryKiB: SyncKdfParams.minMemoryKiB,
  iterations: SyncKdfParams.minIterations,
);

/// An in-memory sync folder that behaves like Drive: names may repeat, each
/// file gets a fresh id and an increasing createdTime.
class FakeSyncFolder implements SyncFolder {
  final Map<String, (SyncFolderEntry, Uint8List)> files = {};
  int _nextId = 0;
  DateTime _clock = DateTime.utc(2026, 1, 1);
  int deletes = 0;

  @override
  Duration settleDelay = Duration.zero;

  /// Names of files Drive would refuse to delete.
  final Set<String> undeletable = {};

  /// Makes the next [read] of a file named [name] return these bytes.
  final Map<String, Uint8List> corruptReads = {};

  List<String> get names => files.values.map((f) => f.$1.name).toList()..sort();

  SyncFolderEntry add(String name, List<int> bytes, {DateTime? createdTime}) {
    _clock = _clock.add(const Duration(seconds: 1));
    final entry = SyncFolderEntry(
      id: 'id${_nextId++}',
      name: name,
      createdTime: createdTime ?? _clock,
      modifiedTime: createdTime ?? _clock,
      size: bytes.length,
      canDelete: !undeletable.contains(name),
    );
    files[entry.id] = (entry, Uint8List.fromList(bytes));
    return entry;
  }

  Uint8List bytesOf(String name) =>
      files.values.firstWhere((f) => f.$1.name == name).$2;

  @override
  Future<List<SyncFolderEntry>> list({String? nameContains}) async => [
        for (final f in files.values)
          if (nameContains == null || f.$1.name.contains(nameContains)) f.$1,
      ];

  @override
  Future<Uint8List> read(SyncFolderEntry entry) async {
    final corrupt = corruptReads[entry.name];
    if (corrupt != null) return corrupt;
    final file = files[entry.id];
    if (file == null) throw StateError('No such file ${entry.name}');
    return file.$2;
  }

  @override
  Future<SyncFolderEntry> create(String name, List<int> bytes) async =>
      add(name, bytes);

  @override
  Future<void> delete(SyncFolderEntry entry) async {
    deletes++;
    files.remove(entry.id);
  }
}

SyncKey testSyncKey([int seed = 1]) => SyncKey(
      Uint8List.fromList(List.generate(16, (i) => seed + i)),
      Uint8List.fromList(List.generate(32, (i) => seed * 7 + i)),
    );
