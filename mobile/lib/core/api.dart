import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

/// Change with --dart-define=API_URL=... to point at another server.
const apiUrl = String.fromEnvironment('API_URL', defaultValue: 'https://to-no-rango.velososolution.com.br');

typedef Json = Map<String, dynamic>;

class ApiException implements Exception {
  ApiException(this.message, [this.status = 0]);
  final String message;
  final int status;

  @override
  String toString() => message;
}

/// The sentence of a ProblemDetails answer, without the .NET parameter name.
String? problemMessage(dynamic body) {
  if (body is! Map) return null;
  final errors = body['errors'];
  final first = errors is Map && errors.isNotEmpty ? (errors.values.first as List).first : null;
  final text = (body['detail'] ?? first ?? body['title']) as String?;
  return text?.replaceAll(RegExp(r"\s*\(Parameter '[^']*'\)"), '').trim();
}

class Api {
  Api({this.token, this.onUnauthorized, http.Client? client}) : _client = client ?? http.Client();

  final String? token;
  final void Function()? onUnauthorized;
  final http.Client _client;

  Uri _uri(String path) => Uri.parse('$apiUrl$path');

  Map<String, String> get _headers => {'Content-Type': 'application/json', if (token != null) 'Authorization': 'Bearer $token'};

  Future<dynamic> get(String path) => _send(() => _client.get(_uri(path), headers: _headers));
  Future<dynamic> post(String path, [Object? body]) => _send(() => _client.post(_uri(path), headers: _headers, body: jsonEncode(body ?? {})));
  Future<dynamic> patch(String path, Object body) => _send(() => _client.patch(_uri(path), headers: _headers, body: jsonEncode(body)));

  Future<dynamic> put(String path, Object body) => _send(() => _client.put(_uri(path), headers: _headers, body: jsonEncode(body)));
  Future<dynamic> delete(String path) => _send(() => _client.delete(_uri(path), headers: _headers));

  Future<dynamic> upload(String path, Uint8List bytes) => _send(() async {
    final request = http.MultipartRequest('POST', _uri(path))
      ..headers.addAll({if (token != null) 'Authorization': 'Bearer $token'})
      ..files.add(http.MultipartFile.fromBytes('file', bytes, filename: 'foto.jpg'));
    return http.Response.fromStream(await _client.send(request));
  });

  /// A file the server only gives to who is signed in.
  Future<Uint8List> file(String path) async {
    final http.Response response;
    try {
      response = await _client.get(_uri(path), headers: _headers).timeout(const Duration(seconds: 60));
    } catch (_) {
      throw ApiException('Sem conexão. Confira a internet e tente de novo.');
    }
    if (response.statusCode != 200) throw ApiException('Não foi possível baixar o arquivo.', response.statusCode);
    return response.bodyBytes;
  }

  /// Raw bytes, or null when the server has nothing to show (204).
  Future<Uint8List?> bytes(String path) async {
    final response = await _client.get(_uri(path)).timeout(const Duration(seconds: 15));
    return response.statusCode == 200 ? response.bodyBytes : null;
  }

  Future<dynamic> _send(Future<http.Response> Function() call) async {
    final http.Response response;
    try {
      response = await call().timeout(const Duration(seconds: 30));
    } catch (_) {
      throw ApiException('Sem conexão. Confira a internet e tente de novo.');
    }

    dynamic body;
    try {
      body = response.bodyBytes.isEmpty ? null : jsonDecode(utf8.decode(response.bodyBytes));
    } catch (_) {
      body = null;
    }

    if (response.statusCode >= 200 && response.statusCode < 300) return body;
    if (response.statusCode == 401 && token != null) onUnauthorized?.call();
    throw ApiException(
      problemMessage(body) ??
          switch (response.statusCode) {
            401 => 'E-mail ou senha incorretos.',
            403 => 'Seu usuário não tem permissão para isso.',
            404 => 'Não encontrado.',
            429 => 'Muitas tentativas. Aguarde um minuto.',
            _ => 'Algo deu errado. Tente de novo.',
          },
      response.statusCode,
    );
  }
}
