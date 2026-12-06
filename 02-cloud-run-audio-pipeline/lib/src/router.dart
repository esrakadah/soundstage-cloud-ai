import 'dart:convert';

import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';
import 'package:soundstage_cloud_run_pipeline/src/audio_pipeline.dart';
import 'package:soundstage_cloud_run_pipeline/src/config.dart';
import 'package:soundstage_cloud_run_pipeline/src/models.dart';
import 'package:soundstage_cloud_run_pipeline/src/signed_upload.dart';

/// Builds the Shelf handler for Cloud Run with `/health`, `/v1/uploads/sign`,
/// `/v1/analyze`, CORS headers, and structured JSON request logging.
Handler buildPipelineHandler({
  required PipelineConfig config,
  required AudioPipelineService pipelineService,
  required SignedUploadService signedUploadService,
  void Function(String line)? logSink,
}) {
  final router = Router()
    // Cloud Run reserves paths ending in `z` (such as `/healthz`), so use `/health`.
    ..get('/health', (Request _) {
      return _jsonResponse(200, {
        'status': 'ok',
        'service': 'soundstage-cloud-run-pipeline',
        'region': config.region,
        'backend': config.aiBackend.wireValue,
        'model': config.modelId,
        'maxInlineWavBytes': config.maxInlineWavBytes,
      });
    })
    ..post('/v1/uploads/sign', (Request request) async {
      final Map<String, Object?> body;
      try {
        body = await _readJsonObject(request);
      } on BadRequestException catch (error) {
        return _jsonResponse(400, {'error': error.message});
      }
      try {
        final uploadRequest = SignedUploadRequest.fromJson(body);
        final signed = await signedUploadService.createUploadUrl(uploadRequest);
        return _jsonResponse(200, signed.toJson());
      } on BadRequestException catch (error) {
        return _jsonResponse(400, {'error': error.message});
      } on Object catch (error) {
        logSink?.call(jsonEncode({'severity': 'ERROR', 'route': '/v1/uploads/sign', 'error': '$error'}));
        return _jsonResponse(500, {'error': 'Failed to create signed upload URL'});
      }
    })
    ..post('/v1/analyze', (Request request) async {
      final Map<String, Object?> body;
      try {
        body = await _readJsonObject(request);
      } on BadRequestException catch (error) {
        return _jsonResponse(400, {'error': error.message});
      }
      try {
        final analyzeRequest = AnalyzeRequest.fromJson(body);
        final response = await pipelineService.analyze(analyzeRequest);
        return _jsonResponse(200, response.toJson());
      } on BadRequestException catch (error) {
        return _jsonResponse(400, {'error': error.message});
      } on PayloadTooLargeException catch (error) {
        return _jsonResponse(413, {
          'error': error.message,
          'sizeBytes': error.sizeBytes,
          'maxBytes': error.maxBytes,
          'nextStep': 'POST /v1/uploads/sign',
        });
      } on Object catch (error) {
        logSink?.call(jsonEncode({'severity': 'ERROR', 'route': '/v1/analyze', 'error': '$error'}));
        return _jsonResponse(500, {'error': 'Internal audio pipeline failure'});
      }
    });

  return const Pipeline()
      .addMiddleware(_corsMiddleware(config.allowedOrigins))
      .addMiddleware(_structuredLogMiddleware(logSink))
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

Response _jsonResponse(int statusCode, Map<String, Object?> body) {
  return Response(
    statusCode,
    body: jsonEncode(body),
    headers: const {'Content-Type': 'application/json; charset=utf-8'},
  );
}

Middleware _corsMiddleware(List<String> allowedOrigins) {
  return (Handler innerHandler) {
    return (Request request) async {
      final origin = request.headers['origin'];
      final allowOrigin = _resolveAllowedOrigin(origin, allowedOrigins);
      final corsHeaders = <String, String>{
        'Access-Control-Allow-Origin': ?allowOrigin,
        'Access-Control-Allow-Methods': 'GET, POST, OPTIONS',
        'Access-Control-Allow-Headers': 'Authorization, Content-Type',
      };

      if (request.method == 'OPTIONS') {
        return Response(204, headers: corsHeaders);
      }
      final response = await innerHandler(request);
      return response.change(headers: corsHeaders);
    };
  };
}

String? _resolveAllowedOrigin(String? requestOrigin, List<String> allowedOrigins) {
  if (allowedOrigins.contains('*')) return '*';
  if (requestOrigin != null && allowedOrigins.contains(requestOrigin)) {
    return requestOrigin;
  }
  return null;
}

Middleware _structuredLogMiddleware(void Function(String line)? logSink) {
  return (Handler innerHandler) {
    return (Request request) async {
      final stopwatch = Stopwatch()..start();
      final response = await innerHandler(request);
      stopwatch.stop();
      logSink?.call(
        jsonEncode({
          'severity': response.statusCode >= 500 ? 'ERROR' : 'INFO',
          'method': request.method,
          'path': '/${request.url.path}',
          'status': response.statusCode,
          'latencyMs': stopwatch.elapsedMilliseconds,
        }),
      );
      return response;
    };
  };
}
