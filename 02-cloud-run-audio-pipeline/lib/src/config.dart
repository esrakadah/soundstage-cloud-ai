/// Which Gemini backend handles transcription requests.
enum AiBackend {
  vertexAi('vertex_ai'),
  mock('mock');

  const AiBackend(this.wireValue);

  final String wireValue;

  static AiBackend parse(String? raw, {required bool hasProjectId}) {
    if (raw == null || raw.trim().isEmpty) {
      return hasProjectId ? AiBackend.vertexAi : AiBackend.mock;
    }
    return switch (raw.trim().toLowerCase()) {
      'vertex_ai' || 'vertexai' || 'vertex' => AiBackend.vertexAi,
      'mock' => AiBackend.mock,
      _ => throw FormatException('Unsupported AI_BACKEND value: $raw'),
    };
  }
}

/// Runtime configuration loaded from Cloud Run or local environment variables.
class PipelineConfig {
  const PipelineConfig({
    this.port = defaultPort,
    this.projectId = '',
    this.region = defaultRegion,
    this.gcsBucket = '',
    this.modelId = defaultModelId,
    this.aiBackend = AiBackend.mock,
    this.allowedOrigins = const ['*'],
    this.requestTimeout = defaultRequestTimeout,
    this.maxInlineWavBytes = defaultMaxInlineWavBytes,
    this.vertexAccessToken = '',
    this.signerServiceAccountEmail = '',
  });

  factory PipelineConfig.fromEnvironment(Map<String, String> env) {
    final portRaw = env['PORT']?.trim() ?? '';
    final port = portRaw.isEmpty ? defaultPort : (int.tryParse(portRaw) ?? defaultPort);
    final projectId = env['GCP_PROJECT_ID']?.trim() ?? '';
    final regionRaw = env['GCP_REGION']?.trim() ?? '';
    final region = regionRaw.isEmpty ? defaultRegion : regionRaw;
    final gcsBucket = env['GCS_BUCKET']?.trim() ?? '';
    final modelRaw = env['GEMINI_MODEL']?.trim() ?? '';
    final modelId = modelRaw.isEmpty ? defaultModelId : modelRaw;
    final aiBackend = AiBackend.parse(env['AI_BACKEND'], hasProjectId: projectId.isNotEmpty);
    final originsRaw = env['ALLOWED_ORIGINS']?.trim() ?? '*';
    final allowedOrigins = originsRaw
        .split(',')
        .map((origin) => origin.trim())
        .where((origin) => origin.isNotEmpty)
        .toList();
    final timeoutMsRaw = env['REQUEST_TIMEOUT_MS']?.trim() ?? '';
    final timeoutMs = timeoutMsRaw.isEmpty
        ? defaultRequestTimeout.inMilliseconds
        : (int.tryParse(timeoutMsRaw) ?? defaultRequestTimeout.inMilliseconds);

    return PipelineConfig(
      port: port,
      projectId: projectId,
      region: region,
      gcsBucket: gcsBucket,
      modelId: modelId,
      aiBackend: aiBackend,
      allowedOrigins: allowedOrigins.isEmpty ? const ['*'] : allowedOrigins,
      requestTimeout: Duration(milliseconds: timeoutMs > 0 ? timeoutMs : defaultRequestTimeout.inMilliseconds),
      vertexAccessToken: env['VERTEX_ACCESS_TOKEN']?.trim() ?? '',
      signerServiceAccountEmail: env['SIGNER_SERVICE_ACCOUNT_EMAIL']?.trim() ?? '',
    );
  }

  static const int defaultPort = 8080;
  static const String defaultRegion = 'europe-west3';

  /// Regional EU default served on `europe-west3`; set `GEMINI_MODEL=gemini-3.8-flash` only when targeting `global`.
  static const String defaultModelId = 'gemini-3.5-flash';
  static const Duration defaultRequestTimeout = Duration(seconds: 8);
  static const int defaultMaxInlineWavBytes = 14 * 1024 * 1024;

  final int port;
  final String projectId;
  final String region;
  final String gcsBucket;
  final String modelId;
  final AiBackend aiBackend;
  final List<String> allowedOrigins;
  final Duration requestTimeout;
  final int maxInlineWavBytes;
  final String vertexAccessToken;
  final String signerServiceAccountEmail;
}
