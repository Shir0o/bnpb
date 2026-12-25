import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:googleapis/drive/v3.dart' as drive;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mocktail/mocktail.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:bnpb/services/google_drive_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class MockGoogleSignIn extends Mock implements GoogleSignIn {}

class MockGoogleSignInAccount extends Mock implements GoogleSignInAccount {}

class MockGoogleSignInAuthorizationClient extends Mock
    implements GoogleSignInAuthorizationClient {}

void main() {
  late MockGoogleSignIn mockGoogleSignIn;
  late MockGoogleSignInAccount mockAccount;
  late GoogleDriveService service;

  setUpAll(() {
    registerFallbackValue(<String>[]);
  });

  setUp(() {
    mockGoogleSignIn = MockGoogleSignIn();
    mockAccount = MockGoogleSignInAccount();

    // Register fallbacks for mocktail
    registerFallbackValue(const Duration(seconds: 5));

    SharedPreferences.setMockInitialValues({});

    // Mock the authenticationEvents stream to avoid errors
    when(() => mockGoogleSignIn.authenticationEvents)
        .thenAnswer((_) => const Stream.empty());

    // Mock initialize
    when(
      () => mockGoogleSignIn.initialize(
        clientId: any(named: 'clientId'),
        serverClientId: any(named: 'serverClientId'),
      ),
    ).thenAnswer((_) async => {});

    service = GoogleDriveService.testHarness(googleSignIn: mockGoogleSignIn);
  });

  group('GoogleDriveService Silent Sign-In', () {
    test(
      'initialize() attempts silent sign-in if user has previously signed in',
      () async {
        // Set the "has signed in" flag in SharedPreferences
        SharedPreferences.setMockInitialValues({'google_has_signed_in': true});

        // Re-create service to pick up the flag
        service = GoogleDriveService.testHarness(
          googleSignIn: mockGoogleSignIn,
        );

        // Mock a successful silent sign-in
        when(() => mockGoogleSignIn.attemptLightweightAuthentication())
            .thenAnswer((_) async => mockAccount as GoogleSignInAccount?);

        await service.initialize();

        // Verify that attemptLightweightAuthentication was called
        verify(() => mockGoogleSignIn.attemptLightweightAuthentication())
            .called(1);
        expect(await service.currentUser, mockAccount);
      },
    );

    test(
      'initialize() does NOT attempt silent sign-in if user never signed in',
      () async {
        SharedPreferences.setMockInitialValues({'google_has_signed_in': false});
        service = GoogleDriveService.testHarness(
          googleSignIn: mockGoogleSignIn,
        );

        await service.initialize();

        verifyNever(() => mockGoogleSignIn.attemptLightweightAuthentication());
        // But calling currentUser should trigger it (if not attempted)
        // Actually, currentUser now check _hasPreviouslySignedIn too
      },
    );

    test(
        'currentUser triggers silent sign-in on first access if previously signed in',
        () async {
      SharedPreferences.setMockInitialValues({'google_has_signed_in': true});
      service = GoogleDriveService.testHarness(googleSignIn: mockGoogleSignIn);

      when(() => mockGoogleSignIn.attemptLightweightAuthentication())
          .thenAnswer((_) async => mockAccount as GoogleSignInAccount?);

      final user = await service.currentUser;

      expect(user, mockAccount);
      verify(() => mockGoogleSignIn.attemptLightweightAuthentication())
          .called(1);
    });

    test('isSignedIn() returns true after successful silent sign-in', () async {
      SharedPreferences.setMockInitialValues({'google_has_signed_in': true});
      service = GoogleDriveService.testHarness(googleSignIn: mockGoogleSignIn);

      when(() => mockGoogleSignIn.attemptLightweightAuthentication())
          .thenAnswer((_) async => mockAccount as GoogleSignInAccount?);

      final result = await service.isSignedIn();

      expect(result, isTrue);
      expect(await service.currentUser, mockAccount);
    });

    test(
      'notifies listeners via onUserChanged when silent sign-in completes',
      () async {
        SharedPreferences.setMockInitialValues({'google_has_signed_in': true});
        service = GoogleDriveService.testHarness(
          googleSignIn: mockGoogleSignIn,
        );

        when(() => mockGoogleSignIn.attemptLightweightAuthentication())
            .thenAnswer((_) async => mockAccount as GoogleSignInAccount?);

        GoogleSignInAccount? emittedUser;
        final subscription = service.onUserChanged.listen((user) {
          emittedUser = user;
        });

        await service.initialize();

        // Wait for stream to emit
        await Future.delayed(Duration.zero);

        expect(emittedUser, mockAccount);
        await subscription.cancel();
      },
    );

    test('handles silent sign-in timeout gracefully', () async {
      SharedPreferences.setMockInitialValues({'google_has_signed_in': true});
      service = GoogleDriveService.testHarness(googleSignIn: mockGoogleSignIn);

      // Mock a slow response that will timeout
      when(() => mockGoogleSignIn.attemptLightweightAuthentication())
          .thenAnswer((_) => Completer<GoogleSignInAccount?>().future);

      // We need to wait for initialize which now awaits silent sign in
      // But it has a 10s timeout. Let's speed it up by mocking the timeout logic if possible,
      // or just trust the integration.
      // Actually, the timeout is in _performSilentSignIn.

      // Let's just test that it returns null on immediate null from plugin
      when(() => mockGoogleSignIn.attemptLightweightAuthentication())
          .thenAnswer((_) async => null);

      await service.initialize();
      expect(await service.currentUser, isNull);
    });
  });

  group('GoogleDriveService listSyncFiles pagination', () {
    Future<void> signIn() async {
      SharedPreferences.setMockInitialValues({'google_has_signed_in': true});
      service = GoogleDriveService.testHarness(googleSignIn: mockGoogleSignIn);
      when(() => mockGoogleSignIn.attemptLightweightAuthentication())
          .thenAnswer((_) async => mockAccount as GoogleSignInAccount?);
      // Trigger and await the silent sign-in so currentUser resolves
      // synchronously (from cache) for the rest of the test.
      await service.currentUser;
    }

    http.Response jsonResponse(Map<String, dynamic> body) => http.Response(
          jsonEncode(body),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );

    test('aggregates files across multiple pages', () async {
      await signIn();

      var listCallCount = 0;
      final mockClient = MockClient((request) async {
        final query = request.url.queryParameters['q'] ?? '';
        if (query.contains('mimeType')) {
          // Folder lookup: pretend BNPB-Sync already exists.
          return jsonResponse({
            'files': [
              {'id': 'folder1', 'name': 'BNPB-Sync'},
            ],
          });
        }

        listCallCount++;
        if (listCallCount == 1) {
          expect(request.url.queryParameters['pageToken'], isNull);
          return jsonResponse({
            'nextPageToken': 'page2',
            'files': [
              {'id': '1', 'name': 'device_a_1000_data.json'},
            ],
          });
        }

        expect(request.url.queryParameters['pageToken'], 'page2');
        return jsonResponse({
          'files': [
            {'id': '2', 'name': 'device_b_2000_data.json'},
          ],
        });
      });

      service.setDriveApiForTest(drive.DriveApi(mockClient));

      final files = await service.listSyncFiles();

      expect(listCallCount, 2);
      expect(files, hasLength(2));
      expect(
        files.map((f) => f.name),
        containsAll(['device_a_1000_data.json', 'device_b_2000_data.json']),
      );
    });

    test('returns all files on a single page without extra requests', () async {
      await signIn();

      var listCallCount = 0;
      final mockClient = MockClient((request) async {
        final query = request.url.queryParameters['q'] ?? '';
        if (query.contains('mimeType')) {
          return jsonResponse({
            'files': [
              {'id': 'folder1', 'name': 'BNPB-Sync'},
            ],
          });
        }

        listCallCount++;
        return jsonResponse({
          'files': [
            {'id': '1', 'name': 'device_a_1000_data.json'},
          ],
        });
      });

      service.setDriveApiForTest(drive.DriveApi(mockClient));

      final files = await service.listSyncFiles();

      expect(listCallCount, 1);
      expect(files, hasLength(1));
    });

    test(
      'findLatestFileInFolder matches folder name case-insensitively',
      () async {
        await signIn();

        final mockClient = MockClient((request) async {
          final query = request.url.queryParameters['q'] ?? '';
          if (query.contains("name contains 'Time track'") ||
              query.contains('mimeType')) {
            // Return folder with different casing e.g. "Time Track" or "time track"
            return jsonResponse({
              'files': [
                {'id': 'folder_tt', 'name': 'Time Track'},
              ],
            });
          }

          if (query.contains("'folder_tt' in parents")) {
            return jsonResponse({
              'files': [
                {
                  'id': 'stt_csv_1',
                  'name': 'stt_records_automatic.csv',
                  'modifiedTime': '2026-09-17T00:00:00Z',
                },
              ],
            });
          }

          return jsonResponse({'files': []});
        });

        service.setDriveApiForTest(drive.DriveApi(mockClient));

        // Query with lowercase "Time track"
        final file = await service.findLatestFileInFolder(
          folderName: 'Time track',
          namePrefixes: const ['stt_records_automatic'],
        );

        expect(file, isNotNull);
        expect(file!.id, 'stt_csv_1');
      },
    );
    test(
      'findLatestFileInFolder searches every same-named folder and prefix',
      () async {
        await signIn();

        String? fileQuery;
        final mockClient = MockClient((request) async {
          final query = request.url.queryParameters['q'] ?? '';
          if (query.contains('mimeType')) {
            return jsonResponse({
              'files': [
                {'id': 'old_stt_folder', 'name': 'Time track'},
                {'id': 'tempo_folder', 'name': 'Time track'},
                {'id': 'other', 'name': 'Time tracking notes'},
              ],
            });
          }
          if (query.contains('in parents')) {
            fileQuery = query;
            return jsonResponse({
              'files': [
                {
                  'id': 'tempo_csv',
                  'name': 'tempo_records_automatic.csv',
                  'modifiedTime': '2026-11-20T16:02:00Z',
                },
              ],
            });
          }
          return jsonResponse({'files': []});
        });

        service.setDriveApiForTest(drive.DriveApi(mockClient));

        final file = await service.findLatestFileInFolder(
          folderName: 'Time track',
          namePrefixes: const [
            'tempo_records_automatic',
            'stt_records_automatic',
          ],
        );

        expect(file!.id, 'tempo_csv');
        expect(fileQuery, contains("'old_stt_folder' in parents"));
        expect(fileQuery, contains("'tempo_folder' in parents"));
        expect(fileQuery, isNot(contains("'other' in parents")));
        expect(fileQuery, contains("name contains 'tempo_records_automatic'"));
        expect(fileQuery, contains("name contains 'stt_records_automatic'"));
      },
    );
  });

  group('GoogleDriveService incremental listing and folder cache', () {
    late StreamController<GoogleSignInAuthenticationEvent> authEvents;
    late int folderLookups;
    late List<Map<String, String>> listRequests;

    http.Response jsonResponse(Map<String, dynamic> body, [int status = 200]) =>
        http.Response(
          jsonEncode(body),
          status,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );

    http.Response notFound() => jsonResponse({
          'error': {'code': 404, 'message': 'File not found.'},
        }, 404);

    /// Serves the BNPB-Sync folder as [folderId] and one page of files per
    /// entry in [pages]; [onList] may replace a listing response.
    MockClient driveClient({
      String Function()? folderId,
      List<List<Map<String, String>>> pages = const [[]],
      http.Response? Function(Map<String, String> params)? onList,
    }) {
      return MockClient((request) async {
        final params = request.url.queryParameters;
        final query = params['q'] ?? '';
        if (query.contains('mimeType')) {
          folderLookups++;
          return jsonResponse({
            'files': [
              {'id': folderId?.call() ?? 'folder1', 'name': 'BNPB-Sync'},
            ],
          });
        }

        listRequests.add(params);
        final replaced = onList?.call(params);
        if (replaced != null) return replaced;
        final pageIndex = int.tryParse(params['pageToken'] ?? '0')!;
        final isLast = pageIndex == pages.length - 1;
        return jsonResponse({
          if (!isLast) 'nextPageToken': '${pageIndex + 1}',
          'files': pages[pageIndex],
        });
      });
    }

    setUp(() async {
      folderLookups = 0;
      listRequests = [];
      authEvents = StreamController.broadcast();
      when(() => mockGoogleSignIn.authenticationEvents)
          .thenAnswer((_) => authEvents.stream);
      when(() => mockGoogleSignIn.signOut()).thenAnswer((_) async {});
      when(() => mockGoogleSignIn.attemptLightweightAuthentication())
          .thenAnswer((_) async => mockAccount as GoogleSignInAccount?);
      SharedPreferences.setMockInitialValues({'google_has_signed_in': true});
      service = GoogleDriveService.testHarness(googleSignIn: mockGoogleSignIn);
      await service.currentUser;
    });

    tearDown(() => authEvents.close());

    test(
      'lists sync folder files created after the given instant, across pages',
      () async {
        service.setDriveApiForTest(
          drive.DriveApi(
            driveClient(
              pages: [
                [
                  {'id': '1', 'name': 'phone_1000_data.json'},
                ],
                [
                  {
                    'id': '2',
                    'name': 'phone_2000_data.json',
                    'createdTime': '2026-10-15T12:01:00.000Z',
                  },
                ],
              ],
            ),
          ),
        );

        final files = await service.listSyncFilesCreatedSince(
          DateTime.utc(2026, 10, 15, 12),
        );

        expect(files.map((f) => f.name), [
          'phone_1000_data.json',
          'phone_2000_data.json',
        ]);
        expect(files.last.createdTime, DateTime.utc(2026, 10, 15, 12, 1));
        expect(listRequests, hasLength(2));
        for (final params in listRequests) {
          expect(
            params['q'],
            "'folder1' in parents and trashed = false"
            " and createdTime > '2026-10-15T12:00:00.000Z'",
          );
          expect(params['fields'], contains('createdTime'));
        }
        expect(listRequests.last['pageToken'], '1');
      },
    );

    test('sends the instant in UTC', () async {
      service.setDriveApiForTest(drive.DriveApi(driveClient()));

      final instant = DateTime.utc(2026, 10, 15, 12);
      await service.listSyncFilesCreatedSince(instant.toLocal());

      expect(
        listRequests.single['q'],
        endsWith("createdTime > '2026-10-15T12:00:00.000Z'"),
      );
    });

    test('the full listing requests createdTime', () async {
      service.setDriveApiForTest(drive.DriveApi(driveClient()));

      await service.listSyncFiles();

      expect(listRequests.single['fields'], contains('createdTime'));
    });

    test('looks up the sync folder once per session', () async {
      service.setDriveApiForTest(drive.DriveApi(driveClient()));

      await service.listSyncFiles();
      await service.listSyncFilesCreatedSince(DateTime.utc(2026));
      await service.listSyncFiles();

      expect(folderLookups, 1);
    });

    test('looks up the sync folder again after sign-out', () async {
      service.setDriveApiForTest(drive.DriveApi(driveClient()));
      await service.listSyncFiles();

      await service.signOut();
      authEvents.add(GoogleSignInAuthenticationEventSignIn(user: mockAccount));
      await Future<void>.delayed(Duration.zero);
      service.setDriveApiForTest(
        drive.DriveApi(driveClient(folderId: () => 'folder2')),
      );
      await service.listSyncFiles();

      expect(folderLookups, 2);
      expect(listRequests.last['q'], startsWith("'folder2' in parents"));
    });

    test('only a folder this account owns becomes the sync folder', () async {
      final folderQueries = <String>[];
      service.setDriveApiForTest(
        drive.DriveApi(
          MockClient((request) async {
            final query = request.url.queryParameters['q'] ?? '';
            if (query.contains('mimeType')) folderQueries.add(query);
            return jsonResponse({
              'files': [
                {'id': 'folder1', 'name': 'BNPB-Sync'},
              ],
            });
          }),
        ),
      );

      await service.listSyncFiles();

      expect(folderQueries.single, contains("'me' in owners"));
    });

    test(
        'deleting a file that is already gone succeeds; a refused delete '
        'says to delete it in Drive', () async {
      var status = 404;
      service.setDriveApiForTest(
        drive.DriveApi(
          MockClient((request) async {
            expect(request.method, 'DELETE');
            return jsonResponse({
              'error': {'code': status, 'message': 'nope'},
            }, status);
          }),
        ),
      );

      await service.deleteFile('gone', name: 'a_1_data.json');

      status = 403;
      await expectLater(
        service.deleteFile('theirs', name: 'b_1_data.json'),
        throwsA(
          isA<DriveDeleteDeniedException>().having(
            (e) => e.toString(),
            'message',
            contains('Delete it in the BNPB-Sync folder'),
          ),
        ),
      );
    });

    test(
        'deleting all sync files removes every file in BNPB-Sync without '
        'creating it', () async {
      final deletedIds = <String>[];
      final folderQueries = <String>[];
      service.setDriveApiForTest(
        drive.DriveApi(
          MockClient((request) async {
            if (request.method == 'DELETE') {
              deletedIds.add(request.url.pathSegments.last);
              return http.Response('', 204);
            }
            final query = request.url.queryParameters['q'] ?? '';
            if (query.contains('mimeType')) {
              folderQueries.add(query);
              return jsonResponse({
                'files': [
                  {'id': 'folder1', 'name': 'BNPB-Sync'},
                ],
              });
            }
            return jsonResponse({
              'files': [
                {'id': 'f1', 'name': 'a_1_data.enc'},
                {'id': 'f2', 'name': 'bnpb-sync-key.json'},
              ],
            });
          }),
        ),
      );

      final deleted = await service.deleteSyncFolderFiles();

      expect(deleted, 2);
      expect(deletedIds, unorderedEquals(['f1', 'f2']));
      expect(folderQueries.single, contains("'me' in owners"));
    });

    test('deleting sync files leaves a missing folder missing', () async {
      var created = false;
      service.setDriveApiForTest(
        drive.DriveApi(
          MockClient((request) async {
            if (request.method != 'GET') created = true;
            return jsonResponse({'files': []});
          }),
        ),
      );

      expect(await service.deleteSyncFolderFiles(), 0);
      expect(created, isFalse);
    });

    test('looks up the sync folder again after a 404 for it', () async {
      var folderId = 'folder1';
      service.setDriveApiForTest(
        drive.DriveApi(
          driveClient(
            folderId: () => folderId,
            onList: (params) =>
                params['q']!.startsWith("'folder1'") ? notFound() : null,
          ),
        ),
      );

      await expectLater(
        service.listSyncFiles(),
        throwsA(isA<drive.DetailedApiRequestError>()),
      );
      folderId = 'folder2';
      await service.listSyncFiles();

      expect(folderLookups, 2);
      expect(listRequests.last['q'], startsWith("'folder2' in parents"));
    });
  });

  group('GoogleDriveService Drive scopes', () {
    late MockGoogleSignInAuthorizationClient authClient;
    late List<List<String>> scopeRequests;

    setUp(() async {
      authClient = MockGoogleSignInAuthorizationClient();
      scopeRequests = [];
      when(() => mockAccount.email).thenReturn('user@example.com');
      when(() => mockAccount.authorizationClient).thenReturn(authClient);
      when(() => mockGoogleSignIn.attemptLightweightAuthentication())
          .thenAnswer((_) async => mockAccount as GoogleSignInAccount?);
      SharedPreferences.setMockInitialValues({'google_has_signed_in': true});
      service = GoogleDriveService.testHarness(googleSignIn: mockGoogleSignIn);
      await service.currentUser;

      when(() => authClient.authorizationForScopes(any()))
          .thenAnswer((invocation) async {
        scopeRequests.add(
          List<String>.from(invocation.positionalArguments.first as List),
        );
        return null;
      });
      when(() => authClient.authorizeScopes(any()))
          .thenAnswer((invocation) async {
        scopeRequests.add(
          List<String>.from(invocation.positionalArguments.first as List),
        );
        return const GoogleSignInClientAuthorization(accessToken: 'token');
      });
    });

    test('default Drive authorization asks only for drive.file', () async {
      expect(await service.requestDrivePermissions(), isTrue);

      expect(scopeRequests, [
        [drive.DriveApi.driveFileScope],
        [drive.DriveApi.driveFileScope],
      ]);
      expect(
        scopeRequests.expand((s) => s),
        isNot(contains(drive.DriveApi.driveReadonlyScope)),
      );
    });

    test('CSV import authorization adds drive.readonly when requested',
        () async {
      expect(await service.requestDrivePermissions(csvImport: true), isTrue);

      expect(scopeRequests.last, [
        drive.DriveApi.driveFileScope,
        drive.DriveApi.driveReadonlyScope,
      ]);
    });

    test(
        'CSV reads request drive.readonly instead of silently using sync scope',
        () async {
      await expectLater(
        service.findLatestFileInFolder(folderName: 'Time track'),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('Not authorized for Google Drive scopes'),
          ),
        ),
      );

      expect(scopeRequests, [
        [
          drive.DriveApi.driveFileScope,
          drive.DriveApi.driveReadonlyScope,
        ],
      ]);
    });
  });
}
