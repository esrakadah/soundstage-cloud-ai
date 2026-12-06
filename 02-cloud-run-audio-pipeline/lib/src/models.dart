/// Structural section of a song predicted by Gemini.
enum LyricSection {
  verse,
  preChorus,
  chorus,
  bridge,
  outro,
  other;

  static LyricSection fromWire(String? raw) {
    if (raw == null) return LyricSection.other;
    for (final value in LyricSection.values) {
      if (value.name == raw) return value;
    }
    return LyricSection.other;
  }
}

/// Origin of a transcription reply. Fallbacks are never disguised as live.
enum TranscriptionSource { model, fallback, mock }

/// How audio bytes entered the pipeline.
enum IngestionMode {
  inlineBase64('inline_base64'),
  gcsUri('gcs_uri');

  const IngestionMode(this.wireValue);

  final String wireValue;
}

/// One transcribed vocal line without model-invented timestamps.
class TranscribedLine {
  const TranscribedLine({
    required this.text,
    this.section = LyricSection.other,
    this.confidence,
  });

  factory TranscribedLine.fromJson(Map<String, Object?> json) {
    final rawConfidence = json[confidenceKey];
    return TranscribedLine(
      text: (json[textKey] as String? ?? '').trim(),
      section: LyricSection.fromWire(json[sectionKey] as String?),
      confidence: rawConfidence is num ? rawConfidence.toDouble().clamp(0.0, 1.0) : null,
    );
  }

  static const String textKey = 'text';
  static const String sectionKey = 'section';
  static const String confidenceKey = 'confidence';

  final String text;
  final LyricSection section;
  final double? confidence;

  Map<String, Object?> toJson() => {
    textKey: text,
    sectionKey: section.name,
    if (confidence != null) confidenceKey: confidence,
  };
}

/// Request body for `POST /v1/uploads/sign`.
class SignedUploadRequest {
  const SignedUploadRequest({
    required this.sessionId,
    required this.takeId,
    required this.contentType,
    required this.sizeBytes,
  });

  factory SignedUploadRequest.fromJson(Map<String, Object?> json) {
    final sessionId = (json['sessionId'] as String? ?? '').trim();
    final takeId = (json['takeId'] as String? ?? '').trim();
    final contentType = (json['contentType'] as String? ?? '').trim();
    final sizeValue = json['sizeBytes'];
    if (sizeValue is! int) {
      throw const BadRequestException('sizeBytes must be an integer');
    }
    return SignedUploadRequest(
      sessionId: sessionId,
      takeId: takeId,
      contentType: contentType,
      sizeBytes: sizeValue,
    );
  }

  final String sessionId;
  final String takeId;
  final String contentType;
  final int sizeBytes;
}

/// Response body for `POST /v1/uploads/sign`.
class SignedUploadResponse {
  const SignedUploadResponse({
    required this.uploadUrl,
    required this.gcsUri,
    required this.objectPath,
    required this.method,
    required this.requiredHeaders,
    required this.expiresAtIso,
    required this.signedMode,
  });

  final String uploadUrl;
  final String gcsUri;
  final String objectPath;
  final String method;
  final Map<String, String> requiredHeaders;
  final String expiresAtIso;
  final String signedMode;

  Map<String, Object?> toJson() => {
    'uploadUrl': uploadUrl,
    'gcsUri': gcsUri,
    'objectPath': objectPath,
    'method': method,
    'requiredHeaders': requiredHeaders,
    'expiresAtIso': expiresAtIso,
    'signedMode': signedMode,
  };
}

/// Request body for `POST /v1/analyze`.
class AnalyzeRequest {
  const AnalyzeRequest({
    required this.sessionId,
    required this.takeId,
    this.inlineWavBase64,
    this.gcsUri,
    this.masterWavBase64,
    this.rangeStartMs,
    this.rangeEndMs,
  });

  factory AnalyzeRequest.fromJson(Map<String, Object?> json) {
    final sessionId = (json['sessionId'] as String? ?? '').trim();
    final takeId = (json['takeId'] as String? ?? '').trim();
    final inlineWavBase64 = (json['inlineWavBase64'] as String?)?.trim();
    final gcsUri = (json['gcsUri'] as String?)?.trim();
    final masterWavBase64 = (json['masterWavBase64'] as String?)?.trim();
    final rangeStartMs = json['rangeStartMs'];
    final rangeEndMs = json['rangeEndMs'];

    if (sessionId.isEmpty || takeId.isEmpty) {
      throw const BadRequestException('sessionId and takeId are required');
    }
    if ((inlineWavBase64 == null || inlineWavBase64.isEmpty) && (gcsUri == null || gcsUri.isEmpty)) {
      throw const BadRequestException('Provide either inlineWavBase64 or gcsUri');
    }
    if (rangeStartMs != null && rangeStartMs is! int) {
      throw const BadRequestException('rangeStartMs must be an integer');
    }
    if (rangeEndMs != null && rangeEndMs is! int) {
      throw const BadRequestException('rangeEndMs must be an integer');
    }

    return AnalyzeRequest(
      sessionId: sessionId,
      takeId: takeId,
      inlineWavBase64: (inlineWavBase64 == null || inlineWavBase64.isEmpty) ? null : inlineWavBase64,
      gcsUri: (gcsUri == null || gcsUri.isEmpty) ? null : gcsUri,
      masterWavBase64: (masterWavBase64 == null || masterWavBase64.isEmpty) ? null : masterWavBase64,
      rangeStartMs: rangeStartMs as int?,
      rangeEndMs: rangeEndMs as int?,
    );
  }

  final String sessionId;
  final String takeId;
  final String? inlineWavBase64;
  final String? gcsUri;
  final String? masterWavBase64;
  final int? rangeStartMs;
  final int? rangeEndMs;
}

/// Deterministic DSP metrics extracted from mono PCM.
class DspSummary {
  const DspSummary({
    required this.durationMs,
    required this.sampleRate,
    required this.bucketMs,
    required this.bucketCount,
    required this.onsetsMs,
    this.alignmentOffsetMs,
    this.alignmentConfidence,
  });

  final int durationMs;
  final int sampleRate;
  final int bucketMs;
  final int bucketCount;
  final List<int> onsetsMs;
  final double? alignmentOffsetMs;
  final double? alignmentConfidence;

  Map<String, Object?> toJson() => {
    'durationMs': durationMs,
    'sampleRate': sampleRate,
    'bucketMs': bucketMs,
    'bucketCount': bucketCount,
    'onsetsMs': onsetsMs,
    if (alignmentOffsetMs != null) 'alignmentOffsetMs': alignmentOffsetMs,
    if (alignmentConfidence != null) 'alignmentConfidence': alignmentConfidence,
  };
}

/// Per-stage latency measurements in milliseconds.
class StageTimings {
  const StageTimings({
    required this.decodeMs,
    required this.dspMs,
    required this.geminiMs,
    required this.totalMs,
  });

  final int decodeMs;
  final int dspMs;
  final int geminiMs;
  final int totalMs;

  Map<String, Object?> toJson() => {
    'decodeMs': decodeMs,
    'dspMs': dspMs,
    'geminiMs': geminiMs,
    'totalMs': totalMs,
  };
}

/// Full pipeline reply returned by `POST /v1/analyze`.
class AnalyzeResponse {
  const AnalyzeResponse({
    required this.sessionId,
    required this.takeId,
    required this.ingestionMode,
    required this.region,
    required this.backend,
    required this.model,
    required this.source,
    required this.lines,
    required this.timings,
    this.fallbackReason,
    this.dsp,
  });

  final String sessionId;
  final String takeId;
  final IngestionMode ingestionMode;
  final String region;
  final String backend;
  final String model;
  final TranscriptionSource source;
  final String? fallbackReason;
  final DspSummary? dsp;
  final List<TranscribedLine> lines;
  final StageTimings timings;

  Map<String, Object?> toJson() => {
    'sessionId': sessionId,
    'takeId': takeId,
    'ingestionMode': ingestionMode.wireValue,
    'region': region,
    'backend': backend,
    'model': model,
    'source': source.name,
    if (fallbackReason != null) 'fallbackReason': fallbackReason,
    if (dsp != null) 'dsp': dsp!.toJson(),
    'lines': lines.map((line) => line.toJson()).toList(),
    'timings': timings.toJson(),
  };
}

/// Mapped to HTTP 400.
class BadRequestException implements Exception {
  const BadRequestException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Mapped to HTTP 413 when inline audio exceeds the 14 MB WAV limit.
class PayloadTooLargeException implements Exception {
  const PayloadTooLargeException(this.message, {required this.sizeBytes, required this.maxBytes});

  final String message;
  final int sizeBytes;
  final int maxBytes;

  @override
  String toString() => message;
}
