import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

typedef Json = Map<String, dynamic>;

class ApiException implements Exception {
  ApiException(this.message, {this.signedOut = false});
  final String message;
  final bool signedOut;
  @override
  String toString() => message;
}

class UploadFile {
  UploadFile(this.name, this.bytes);
  final String name;
  final Uint8List bytes;
}

/// The server's methods, named after the files in `rx_store/api`.
abstract class Api {
  String? token;
  Future<dynamic> get(String method, [Map<String, String> query = const {}]);
  Future<dynamic> post(String method, [Json body = const {}]);
  Future<dynamic> upload(String method, Map<String, String> fields, List<UploadFile> files);
  Future<Uint8List> bytes(String method, Map<String, String> query);

  /// Full address of a product picture, or null when there is none.
  String? imageUrl(String? path);
}

class HttpApi extends Api {
  HttpApi(this.baseUrl, [http.Client? client]) : _client = client ?? http.Client();
  final String baseUrl;
  final http.Client _client;

  static const _timeout = Duration(seconds: 25);

  Uri _uri(String method, [Map<String, String>? query]) =>
      Uri.parse('$baseUrl/api/method/rx_store.api.$method').replace(queryParameters: query);

  Map<String, String> get _headers => {
    'Accept': 'application/json',
    if (token != null) 'Authorization': 'RxBearer $token',
  };

  Future<http.Response> _send(Future<http.Response> Function() request) async {
    final http.Response r;
    try {
      r = await request().timeout(_timeout);
    } catch (_) {
      throw ApiException('Could not reach the pharmacy. Check your connection and try again.');
    }
    if (r.statusCode >= 200 && r.statusCode < 300) return r;
    throw errorFrom(r.statusCode, r.body);
  }

  static ApiException errorFrom(int status, String body) {
    Json data = {};
    try {
      data = jsonDecode(body) as Json;
    } catch (_) {}
    if (status == 401 || data['exc_type'] == 'AuthenticationError') {
      return ApiException('Sign in to continue.', signedOut: true);
    }
    try {
      final messages = jsonDecode(data['_server_messages'] as String) as List;
      final text = messages
          .map((m) => (jsonDecode(m as String) as Json)['message'].toString())
          .join('\n')
          .replaceAll(RegExp(r'<br\s*/?>'), '\n')
          .replaceAll(RegExp('<[^>]*>'), '')
          .trim();
      if (text.isNotEmpty && status != 403) return ApiException(text);
    } catch (_) {}
    return ApiException(
      status == 429
          ? 'Too many tries. Wait a few minutes and try again.'
          : 'Something went wrong at the pharmacy. Try again in a moment.',
    );
  }

  dynamic _message(http.Response r) => (jsonDecode(utf8.decode(r.bodyBytes)) as Json)['message'];

  @override
  Future<dynamic> get(String method, [Map<String, String> query = const {}]) async =>
      _message(await _send(() => _client.get(_uri(method, query), headers: _headers)));

  @override
  Future<dynamic> post(String method, [Json body = const {}]) async => _message(
    await _send(
      () => _client.post(
        _uri(method),
        headers: {..._headers, 'Content-Type': 'application/json'},
        body: jsonEncode(body),
      ),
    ),
  );

  @override
  Future<dynamic> upload(String method, Map<String, String> fields, List<UploadFile> files) async {
    final request = http.MultipartRequest('POST', _uri(method))
      ..headers.addAll(_headers)
      ..fields.addAll(fields)
      ..files.addAll(files.map((f) => http.MultipartFile.fromBytes('files', f.bytes, filename: f.name)));
    return _message(await _send(() async => http.Response.fromStream(await _client.send(request))));
  }

  @override
  Future<Uint8List> bytes(String method, Map<String, String> query) async =>
      (await _send(() => _client.get(_uri(method, query), headers: _headers))).bodyBytes;

  @override
  String? imageUrl(String? path) =>
      path == null ? null : (path.startsWith('http') ? path : '$baseUrl${Uri.encodeFull(path)}');
}
