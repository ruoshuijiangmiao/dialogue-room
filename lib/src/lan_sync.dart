import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'project_data.dart';

class SyncSnapshot {
  const SyncSnapshot(
      {required this.project,
      required this.revision,
      this.canReplaceProject = false});

  final ProjectData project;
  final int revision;
  final bool canReplaceProject;
}

class SyncConflict implements Exception {
  const SyncConflict(this.remoteProject);

  final ProjectData remoteProject;

  @override
  String toString() => 'Project changed on the host';
}

abstract interface class ProjectSyncClient {
  Uri get baseUri;
  String get connectionCode;

  Future<SyncSnapshot> readProject();

  Future<ProjectData> writeProject(ProjectData project,
      {required int baseRevision});

  Future<ProjectData> replaceProject(ProjectData project,
      {required int baseRevision, required String baseProjectId});
}

class LocalSyncHost {
  LocalSyncHost({
    required this.readProject,
    required this.writeProject,
    this.replaceProject,
    this.port = 47821,
  }) : _connectionCode = _newConnectionCode();

  final Future<ProjectData> Function() readProject;
  final Future<void> Function(ProjectData project) writeProject;
  final Future<void> Function(ProjectData project, ProjectData expected)?
      replaceProject;
  final int port;
  final String _connectionCode;
  HttpServer? _server;
  Future<void> _writeQueue = Future<void>.value();

  int get boundPort => _server?.port ?? port;
  String get connectionCode => _connectionCode;
  bool get isRunning => _server != null;

  Future<void> start() async {
    if (_server != null) return;
    _server =
        await HttpServer.bind(InternetAddress.anyIPv4, port, shared: true);
    _server!.listen((request) => unawaited(_handle(request)));
  }

  Future<void> close() async {
    final server = _server;
    _server = null;
    await server?.close(force: true);
  }

  Future<void> _handle(HttpRequest request) async {
    try {
      if (request.uri.path == '/api/health' && request.method == 'GET') {
        await _respond(request, HttpStatus.ok, {'status': 'ok'});
        return;
      }
      if (request.uri.path != '/api/state') {
        await _respond(request, HttpStatus.notFound, {'error': 'NOT_FOUND'});
        return;
      }
      final remoteAddress = request.connectionInfo?.remoteAddress;
      if (remoteAddress == null || !_isPrivateIPv4(remoteAddress)) {
        await _respond(request, HttpStatus.forbidden, {'error': 'LAN_ONLY'});
        return;
      }
      if (!_authorized(request)) {
        await _respond(
            request, HttpStatus.unauthorized, {'error': 'UNAUTHORIZED'});
        return;
      }
      if (request.method == 'GET') {
        final project = await readProject();
        await _respond(request, HttpStatus.ok, {
          'revision': project.serverRevision,
          'project': project.toJson(),
          'canReplaceProject': replaceProject != null,
        });
        return;
      }
      if (request.method == 'PUT') {
        try {
          await _enqueueWrite(request);
        } on SyncConflict catch (conflict) {
          await _respond(request, HttpStatus.conflict, {
            'error': 'REVISION_CONFLICT',
            'revision': conflict.remoteProject.serverRevision,
            'project': conflict.remoteProject.toJson(),
          });
        }
        return;
      }
      request.response.headers.set(HttpHeaders.allowHeader, 'GET, PUT');
      await _respond(request, HttpStatus.methodNotAllowed,
          {'error': 'METHOD_NOT_ALLOWED'});
    } on FormatException {
      await _respond(request, HttpStatus.badRequest, {'error': 'INVALID_JSON'});
    } on _InvalidRequest {
      await _respond(
          request, HttpStatus.badRequest, {'error': 'INVALID_REQUEST'});
    } on _PayloadTooLarge {
      await _respond(request, HttpStatus.requestEntityTooLarge,
          {'error': 'PAYLOAD_TOO_LARGE'});
    } catch (_) {
      await _respond(
          request, HttpStatus.internalServerError, {'error': 'INTERNAL_ERROR'});
    }
  }

  Future<void> _enqueueWrite(HttpRequest request) {
    final operation = _writeQueue.then((_) => _acceptWrite(request));
    _writeQueue = operation.catchError((Object _) {});
    return operation;
  }

  Future<void> _acceptWrite(HttpRequest request) async {
    const maxBodyBytes = 4 * 1024 * 1024;
    if (request.contentLength > maxBodyBytes) {
      throw const _PayloadTooLarge();
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in request) {
      if (bytes.length + chunk.length > maxBodyBytes) {
        throw const _PayloadTooLarge();
      }
      bytes.add(chunk);
    }
    final decoded = jsonDecode(utf8.decode(bytes.takeBytes()));
    if (decoded is! Map) throw const _InvalidRequest();
    final body = _asStringKeyedMap(decoded);
    if (body['baseRevision'] is! int || body['project'] is! Map) {
      throw const _InvalidRequest();
    }
    if (body.containsKey('replaceProject') && body['replaceProject'] is! bool) {
      throw const _InvalidRequest();
    }
    final isReplacement = body['replaceProject'] == true;
    if (isReplacement && body['baseProjectId'] is! String) {
      throw const _InvalidRequest();
    }
    if (isReplacement && replaceProject == null) {
      await _respond(request, HttpStatus.notImplemented,
          {'error': 'REPLACEMENT_NOT_SUPPORTED'});
      return;
    }
    final current = await readProject();
    final baseRevision = body['baseRevision'] as int?;
    if (baseRevision != current.serverRevision ||
        (isReplacement && body['baseProjectId'] != current.id)) {
      await _respond(request, HttpStatus.conflict, {
        'error': 'REVISION_CONFLICT',
        'revision': current.serverRevision,
        'project': current.toJson(),
      });
      return;
    }
    late final ProjectData incoming;
    try {
      incoming =
          ProjectData.fromJson(_asStringKeyedMap(body['project'] as Map));
    } on _InvalidRequest {
      rethrow;
    } on Object {
      throw const _InvalidRequest();
    }
    if (!isReplacement && incoming.id != current.id) {
      await _respond(
          request, HttpStatus.badRequest, {'error': 'PROJECT_MISMATCH'});
      return;
    }
    final nextRevision = isReplacement
        ? max(current.revision, incoming.revision) + 1
        : current.revision + 1;
    final saved = incoming.copyWith(
      revision: nextRevision,
      serverRevision: current.serverRevision + 1,
      syncedRevision: nextRevision,
    );
    try {
      if (isReplacement) {
        await replaceProject!(saved, current);
      } else {
        await writeProject(saved);
      }
    } on SyncConflict {
      rethrow;
    }
    await _respond(request, HttpStatus.ok, {
      'revision': saved.serverRevision,
      'project': saved.toJson(),
    });
  }

  static Map<String, dynamic> _asStringKeyedMap(Map value) {
    try {
      return Map<String, dynamic>.from(value);
    } on Object {
      throw const _InvalidRequest();
    }
  }

  bool _authorized(HttpRequest request) =>
      request.headers.value(HttpHeaders.authorizationHeader) ==
      'Bearer $_connectionCode';

  Future<void> _respond(
      HttpRequest request, int status, Map<String, Object?> body) async {
    request.response.statusCode = status;
    request.response.headers.contentType = ContentType.json;
    request.response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    request.response.write(jsonEncode(body));
    await request.response.close();
  }

  static Future<List<String>> localAddresses() async {
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLoopback: false,
    );
    return interfaces
        .expand((interface) => interface.addresses)
        .where(_isPrivateIPv4)
        .map((address) => address.address)
        .toSet()
        .toList()
      ..sort();
  }

  static bool _isPrivateIPv4(InternetAddress address) {
    if (address.type != InternetAddressType.IPv4) return false;
    final bytes = address.rawAddress;
    return address.isLoopback ||
        bytes[0] == 10 ||
        (bytes[0] == 172 && bytes[1] >= 16 && bytes[1] <= 31) ||
        (bytes[0] == 192 && bytes[1] == 168) ||
        (bytes[0] == 169 && bytes[1] == 254);
  }
}

class _PayloadTooLarge implements Exception {
  const _PayloadTooLarge();
}

class _InvalidRequest implements Exception {
  const _InvalidRequest();
}

class LocalSyncClient implements ProjectSyncClient {
  LocalSyncClient(String address, this.connectionCode)
      : baseUri = _normalizeAddress(address);

  @override
  final Uri baseUri;
  @override
  final String connectionCode;

  @override
  Future<SyncSnapshot> readProject() async {
    final response = await _request('GET');
    if (response.statusCode != HttpStatus.ok) {
      throw const HttpException('无法读取 Windows 主机上的项目');
    }
    return _snapshot(response.body);
  }

  @override
  Future<ProjectData> writeProject(ProjectData project,
      {required int baseRevision}) async {
    return _writeProject(project, baseRevision: baseRevision);
  }

  @override
  Future<ProjectData> replaceProject(ProjectData project,
      {required int baseRevision, required String baseProjectId}) async {
    // Check capability before writing, including when both project IDs match.
    // Older hosts ignore unknown PUT fields and must never receive this write.
    final current = await readProject();
    if (!current.canReplaceProject) {
      throw const HttpException('电脑版本不支持整项目覆盖，请先更新 PC 端。');
    }
    if (current.revision != baseRevision ||
        current.project.id != baseProjectId) {
      throw SyncConflict(current.project);
    }
    return _writeProject(project,
        baseRevision: baseRevision, baseProjectId: baseProjectId);
  }

  Future<ProjectData> _writeProject(ProjectData project,
      {required int baseRevision, String? baseProjectId}) async {
    final response = await _request('PUT', body: {
      'baseRevision': baseRevision,
      'project': project.toJson(),
      if (baseProjectId != null) ...{
        'replaceProject': true,
        'baseProjectId': baseProjectId,
      },
    });
    if (response.statusCode == HttpStatus.conflict) {
      throw SyncConflict(_snapshot(response.body).project);
    }
    if (response.statusCode != HttpStatus.ok) {
      throw const HttpException('项目同步失败');
    }
    return _snapshot(response.body).project;
  }

  Future<HttpClientResponseBody> _request(String method,
      {Map<String, Object?>? body}) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
    try {
      final uri = baseUri.resolve('/api/state');
      final request =
          method == 'GET' ? await client.getUrl(uri) : await client.putUrl(uri);
      request.headers
          .set(HttpHeaders.authorizationHeader, 'Bearer $connectionCode');
      request.headers.contentType = ContentType.json;
      if (body != null) request.add(utf8.encode(jsonEncode(body)));
      final response =
          await request.close().timeout(const Duration(seconds: 8));
      final contents = await utf8.decoder.bind(response).join();
      return HttpClientResponseBody(response.statusCode, contents);
    } finally {
      client.close(force: true);
    }
  }

  SyncSnapshot _snapshot(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is! Map || decoded['project'] is! Map) {
        throw const FormatException();
      }
      final map = Map<String, dynamic>.from(decoded);
      final revision = map['revision'];
      if (revision != null && revision is! int) throw const FormatException();
      return SyncSnapshot(
        project: ProjectData.fromJson(
            LocalSyncHost._asStringKeyedMap(map['project'] as Map)),
        revision: revision as int? ?? 0,
        canReplaceProject: map['canReplaceProject'] == true,
      );
    } on Object catch (error) {
      throw HttpException('主机返回的数据无效: $error');
    }
  }

  static Uri _normalizeAddress(String address) {
    final trimmed = address.trim();
    final withScheme = trimmed.contains('://') ? trimmed : 'http://$trimmed';
    final uri = Uri.parse(withScheme);
    if (uri.scheme != 'http' || uri.host.isEmpty || uri.userInfo.isNotEmpty) {
      throw const FormatException('请输入有效的局域网地址，例如 http://192.168.1.20:47821');
    }
    final parsedAddress = InternetAddress.tryParse(uri.host);
    if (parsedAddress == null || !LocalSyncHost._isPrivateIPv4(parsedAddress)) {
      throw const FormatException('为避免连接码发往外部网络，只允许连接本机或私有局域网 IPv4 地址');
    }
    return uri;
  }
}

class HttpClientResponseBody {
  const HttpClientResponseBody(this.statusCode, this.body);

  final int statusCode;
  final String body;
}

String _newConnectionCode() {
  final bytes = List<int>.generate(18, (_) => Random.secure().nextInt(256));
  return base64Url.encode(bytes).replaceAll('=', '');
}
