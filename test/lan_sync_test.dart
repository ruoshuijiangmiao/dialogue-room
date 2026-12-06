import 'dart:convert';
import 'dart:io';

import 'package:dialogue_studio/src/lan_sync.dart';
import 'package:dialogue_studio/src/project_data.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('replaces a different project and preserves the expected snapshot',
      () async {
    final original =
        ProjectData.demo().copyWith(revision: 7, serverRevision: 4);
    var stored = original;
    ProjectData? preserved;
    final host = LocalSyncHost(
      port: 0,
      readProject: () async => stored,
      writeProject: (project) async => stored = project,
      replaceProject: (project, expected) async {
        preserved = expected;
        stored = project;
      },
    );
    await host.start();
    addTearDown(host.close);
    final client =
        LocalSyncClient('127.0.0.1:${host.boundPort}', host.connectionCode);
    final phone = ProjectData(
      id: 'phone-project',
      name: '手机项目',
      characters: original.characters,
      scenes: original.scenes,
      revision: 20,
    );

    final saved = await client.replaceProject(phone,
        baseRevision: 4, baseProjectId: original.id);

    expect(saved.id, 'phone-project');
    expect(stored.name, '手机项目');
    expect(saved.serverRevision, 5);
    expect(saved.revision, 21);
    expect(saved.syncedRevision, saved.revision);
    expect(preserved?.toJson(), original.toJson());
    await expectLater(
      client.writeProject(original, baseRevision: saved.serverRevision),
      throwsA(isA<HttpException>()),
    );
    expect(stored.id, 'phone-project');
  });

  test('serializes concurrent replacements with the same confirmation',
      () async {
    var stored = ProjectData.demo();
    final original = stored;
    final host = LocalSyncHost(
      port: 0,
      readProject: () async => stored,
      writeProject: (project) async => stored = project,
      replaceProject: (project, _) async {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        stored = project;
      },
    );
    await host.start();
    addTearDown(host.close);
    final client =
        LocalSyncClient('127.0.0.1:${host.boundPort}', host.connectionCode);
    final results = await Future.wait<Object>([
      for (final name in ['覆盖 A', '覆盖 B'])
        client
            .replaceProject(original.copyWith(name: name),
                baseRevision: 0, baseProjectId: original.id)
            .then<Object>((project) => project,
                onError: (Object error) => error),
    ]);
    expect(results.whereType<ProjectData>(), hasLength(1));
    expect(results.whereType<SyncConflict>(), hasLength(1));
    expect(stored.serverRevision, 1);
  });

  test('rejects replacement when host backup fails', () async {
    final original = ProjectData.demo();
    var stored = original;
    final host = LocalSyncHost(
      port: 0,
      readProject: () async => stored,
      writeProject: (project) async => stored = project,
      replaceProject: (_, __) async => throw StateError('backup failed'),
    );
    await host.start();
    addTearDown(host.close);
    final client =
        LocalSyncClient('127.0.0.1:${host.boundPort}', host.connectionCode);
    await expectLater(
      client.replaceProject(original.copyWith(name: '不应覆盖'),
          baseRevision: 0, baseProjectId: original.id),
      throwsA(isA<HttpException>()),
    );
    expect(stored.toJson(), original.toJson());
  });

  test('server rejects stale confirmations and writer conflicts', () async {
    final original = ProjectData.demo().copyWith(serverRevision: 3);
    var writes = 0;
    var rejectWriter = false;
    final host = LocalSyncHost(
      port: 0,
      readProject: () async => original,
      writeProject: (_) async => writes++,
      replaceProject: (_, __) async {
        if (rejectWriter) throw SyncConflict(original);
        writes++;
      },
    );
    await host.start();
    addTearDown(host.close);
    final http = HttpClient();
    addTearDown(() => http.close(force: true));
    for (final base in [
      (2, original.id),
      (3, 'another-project'),
      (3, original.id)
    ]) {
      rejectWriter = base.$1 == 3 && base.$2 == original.id;
      final request = await http
          .putUrl(Uri.parse('http://127.0.0.1:${host.boundPort}/api/state'));
      request.headers.set(
          HttpHeaders.authorizationHeader, 'Bearer ${host.connectionCode}');
      request.headers.contentType = ContentType.json;
      request.add(utf8.encode(jsonEncode({
        'replaceProject': true,
        'baseRevision': base.$1,
        'baseProjectId': base.$2,
        'project': original.toJson(),
      })));
      final response = await request.close();
      expect(response.statusCode, HttpStatus.conflict);
      await response.drain<void>();
    }
    expect(writes, 0);
  });

  test('does not send PUT to an old host without replacement capability',
      () async {
    final original = ProjectData.demo();
    var putCount = 0;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      if (request.method == 'PUT') putCount++;
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode({
        'revision': original.serverRevision,
        'project': original.toJson(),
      }));
      await request.response.close();
    });
    final client = LocalSyncClient('127.0.0.1:${server.port}', 'code');
    await expectLater(
      client.replaceProject(original.copyWith(name: '不应覆盖'),
          baseRevision: 0, baseProjectId: original.id),
      throwsA(isA<HttpException>()),
    );
    expect(putCount, 0);
  });

  test(
      'accepts a write based on the current revision and rejects a stale write',
      () async {
    var stored = ProjectData.demo();
    final host = LocalSyncHost(
      port: 0,
      readProject: () async => stored,
      writeProject: (project) async => stored = project,
    );
    await host.start();
    addTearDown(host.close);
    final client = LocalSyncClient(
        'http://127.0.0.1:${host.boundPort}', host.connectionCode);

    final first = await client.readProject();
    final updated = first.project.copyWith(name: '示例项目修订版');
    final saved =
        await client.writeProject(updated, baseRevision: first.revision);

    expect(saved.name, '示例项目修订版');
    expect(saved.serverRevision, 1);
    await expectLater(
      client.writeProject(first.project, baseRevision: first.revision),
      throwsA(isA<SyncConflict>()),
    );
    expect(stored.name, '示例项目修订版');
  });

  test('serializes concurrent writes with the same base revision', () async {
    var stored = ProjectData.demo();
    final host = LocalSyncHost(
      port: 0,
      readProject: () async => stored,
      writeProject: (project) async {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        stored = project;
      },
    );
    await host.start();
    addTearDown(host.close);
    final client =
        LocalSyncClient('127.0.0.1:${host.boundPort}', host.connectionCode);
    final snapshot = await client.readProject();

    final results = await Future.wait<Object>([
      for (final name in ['版本 A', '版本 B'])
        client
            .writeProject(snapshot.project.copyWith(name: name),
                baseRevision: snapshot.revision)
            .then<Object>((project) => project,
                onError: (Object error) => error),
    ]);

    expect(results.whereType<ProjectData>(), hasLength(1));
    expect(results.whereType<SyncConflict>(), hasLength(1));
    expect(stored.serverRevision, 1);
  });

  test('rejects project reads with an incorrect connection code', () async {
    final host = LocalSyncHost(
      port: 0,
      readProject: () async => ProjectData.demo(),
      writeProject: (_) async {},
    );
    await host.start();
    addTearDown(host.close);
    final client =
        LocalSyncClient('127.0.0.1:${host.boundPort}', 'incorrect-code');

    await expectLater(client.readProject(), throwsA(isA<HttpException>()));
  });

  test('returns a bad request for a malformed state payload', () async {
    final host = LocalSyncHost(
      port: 0,
      readProject: () async => ProjectData.demo(),
      writeProject: (_) async {},
    );
    await host.start();
    addTearDown(host.close);

    final httpClient = HttpClient();
    try {
      final request = await httpClient
          .putUrl(Uri.parse('http://127.0.0.1:${host.boundPort}/api/state'));
      request.headers.set(
          HttpHeaders.authorizationHeader, 'Bearer ${host.connectionCode}');
      request.headers.contentType = ContentType.json;
      request.add(utf8.encode('{"baseRevision":0,"project":[]}'));
      final response = await request.close();

      expect(response.statusCode, HttpStatus.badRequest);
      await response.drain<void>();
    } finally {
      httpClient.close(force: true);
    }
  });

  test('only allows loopback or private IPv4 host addresses', () {
    expect(() => LocalSyncClient('example.com', 'code'), throwsFormatException);
    expect(() => LocalSyncClient('http://8.8.8.8:47821', 'code'),
        throwsFormatException);
    expect(() => LocalSyncClient('http://192.168.1.20:47821', 'code'),
        returnsNormally);
  });
}
