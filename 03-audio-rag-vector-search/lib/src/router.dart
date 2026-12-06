import 'dart:convert';

import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';
import 'package:soundstage_audio_rag/src/models.dart';
import 'package:soundstage_audio_rag/src/prompt_chain.dart';

/// Builds the Shelf HTTP handler for Stage 3 Audio & Lyric RAG.
Handler buildRagHandler({
  required AudioRagPipeline pipeline,
  required String region,
  required String vectorStoreName,
  List<String> allowedOrigins = const ['*'],
  void Function(String line)? logSink,
}) {
  final router = Router()
    ..get('/health', (Request _) {
      return _jsonResponse(200, {
        'status': 'ok',
        'service': 'soundstage-audio-rag',
        'region': region,
        'vectorStore': vectorStoreName,
        'synthesizer': pipeline.synthesizer.backendName,
        'embeddingDimensions': pipeline.embeddings.dimensions,
      });
    })
    ..post('/v1/sessions/index', (Request request) async {
      final Map<String, Object?> body;
      try {
        body = await _readJsonObject(request);
      } on BadRequestException catch (error) {
        return _jsonResponse(400, {'error': error.message});
      }
      try {
        final indexRequest = IndexRequest.fromJson(body);
        final count = await pipeline.indexChunks(indexRequest.chunks);
        return _jsonResponse(200, {'indexedCount': count});
      } on BadRequestException catch (error) {
        return _jsonResponse(400, {'error': error.message});
      } on Object catch (error) {
        logSink?.call(jsonEncode({'severity': 'ERROR', 'route': '/v1/sessions/index', 'error': '$error'}));
        return _jsonResponse(500, {'error': 'Failed to index studio chunks'});
      }
    })
    ..post('/v1/rag/query', (Request request) async {
      final Map<String, Object?> body;
      try {
        body = await _readJsonObject(request);
      } on BadRequestException catch (error) {
        return _jsonResponse(400, {'error': error.message});
      }
      try {
        final queryRequest = QueryRequest.fromJson(body);
        final answer = await pipeline.query(queryRequest);
        return _jsonResponse(200, answer.toJson());
      } on BadRequestException catch (error) {
        return _jsonResponse(400, {'error': error.message});
      } on Object catch (error) {
        logSink?.call(jsonEncode({'severity': 'ERROR', 'route': '/v1/rag/query', 'error': '$error'}));
        return _jsonResponse(500, {'error': 'Failed to run RAG query'});
      }
    });

  return const Pipeline()
      .addMiddleware(_corsMiddleware(allowedOrigins))
      .addMiddleware(_logMiddleware(logSink))
      .addHandler(router.call);
}

Future<Map<String, Object?>> _readJsonObject(Request request) async {
  final raw = await request.readAsString();
  if (raw.trim().isEmpty) {
    throw const BadRequestException('Request body must be a JSON object');
  }
  final Object? decoded;
  try {
    decoded = jsonDecode(raw);
  } on FormatException {
    throw const BadRequestException('Request body is not valid JSON');
  }
  if (decoded is! Map<String, Object?>) {
    throw const BadRequestException('Request body must be a JSON object');
  }
  return decoded;
}

Response _jsonResponse(int statusCode, Map<String, Object?> body) => Response(
  statusCode,
  body: jsonEncode(body),
  headers: const {'Content-Type': 'application/json; charset=utf-8'},
);

Middleware _corsMiddleware(List<String> allowedOrigins) {
  return (Handler innerHandler) {
    return (Request request) async {
      final origin = request.headers['origin'];
      final allowOrigin = allowedOrigins.contains('*')
          ? '*'
          : (origin != null && allowedOrigins.contains(origin) ? origin : null);
      final headers = <String, String>{
        'Access-Control-Allow-Origin': ?allowOrigin,
        'Access-Control-Allow-Methods': 'GET, POST, OPTIONS',
        'Access-Control-Allow-Headers': 'Authorization, Content-Type',
      };
      if (request.method == 'OPTIONS') return Response(204, headers: headers);
      final response = await innerHandler(request);
      return response.change(headers: headers);
    };
  };
}

Middleware _logMiddleware(void Function(String line)? logSink) {
  return (Handler innerHandler) {
    return (Request request) async {
      final watch = Stopwatch()..start();
      final response = await innerHandler(request);
      watch.stop();
      logSink?.call(
        jsonEncode({
          'severity': response.statusCode >= 500 ? 'ERROR' : 'INFO',
          'method': request.method,
          'path': '/${request.url.path}',
          'status': response.statusCode,
          'latencyMs': watch.elapsedMilliseconds,
        }),
      );
      return response;
    };
  };
}
