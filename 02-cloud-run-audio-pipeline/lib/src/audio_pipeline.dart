import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:soundstage_cloud_run_pipeline/src/config.dart';
import 'package:soundstage_cloud_run_pipeline/src/models.dart';
import 'package:soundstage_cloud_run_pipeline/src/vertex_gemini_client.dart';
import 'package:soundstage_dsp_alignment/soundstage_dsp_alignment.dart';

/// Optional reader used to fetch GCS objects for server-side DSP when a request
/// passes `gcsUri` without `inlineWavBase64`.
typedef GcsObjectReader = Future<Uint8List?> Function(String gcsUri);

/// Runs deterministic Dart DSP (WAV decode, 20 ms peaks, vocal onset detection,
/// optional FFT take alignment) and wraps Gemini transcription behind an 8-second
/// circuit breaker.
class AudioPipelineService {
  AudioPipelineService({
    required this.config,
    required GeminiAudioClient geminiClient,
    GcsObjectReader? gcsObjectReader,
  }) : _geminiClient = geminiClient,
       _gcsObjectReader = gcsObjectReader;

  final PipelineConfig config;
  final GeminiAudioClient _geminiClient;
  final GcsObjectReader? _gcsObjectReader;
  final Map<String, List<TranscribedLine>> _replayCache = {};

  static const int _maxReplayEntries = 64;

  Future<AnalyzeResponse> analyze(AnalyzeRequest request) async {
    final totalStopwatch = Stopwatch()..start();
    final decodeStopwatch = Stopwatch();
    final dspStopwatch = Stopwatch();
    final geminiStopwatch = Stopwatch();

    final hasInline = request.inlineWavBase64 != null;
    final hasGcs = request.gcsUri != null;
    final ingestionMode = hasGcs && !hasInline ? IngestionMode.gcsUri : IngestionMode.inlineBase64;

    Uint8List? inlineWavBytes;
    if (hasInline) {
      decodeStopwatch.start();
      inlineWavBytes = _decodeBase64Wav(request.inlineWavBase64!);
      decodeStopwatch.stop();
      if (inlineWavBytes.length > config.maxInlineWavBytes) {
        throw PayloadTooLargeException(
          'Inline WAV (${inlineWavBytes.length} bytes) exceeds ${config.maxInlineWavBytes} bytes. '
          'Call POST /v1/uploads/sign and pass gcsUri instead.',
          sizeBytes: inlineWavBytes.length,
          maxBytes: config.maxInlineWavBytes,
        );
      }
    }

    var dspWavBytes = inlineWavBytes;
    if (dspWavBytes == null && hasGcs && _gcsObjectReader != null) {
      decodeStopwatch.start();
      dspWavBytes = await _gcsObjectReader(request.gcsUri!);
      decodeStopwatch.stop();
    }

    DspSummary? dspSummary;
    if (dspWavBytes != null) {
      dspStopwatch.start();
      dspSummary = _runDsp(
        wavBytes: dspWavBytes,
        masterWavBase64: request.masterWavBase64,
        rangeStartMs: request.rangeStartMs,
        rangeEndMs: request.rangeEndMs,
      );
      dspStopwatch.stop();
    }

    geminiStopwatch.start();
    final outcome = await _transcribeWithCircuitBreaker(
      cacheKey: '${request.sessionId}/${request.takeId}',
      inlineWavBytes: inlineWavBytes,
      gcsUri: request.gcsUri,
    );
    geminiStopwatch.stop();
    totalStopwatch.stop();

    return AnalyzeResponse(
      sessionId: request.sessionId,
      takeId: request.takeId,
      ingestionMode: ingestionMode,
      region: config.region,
      backend: config.aiBackend.wireValue,
      model: config.modelId,
      source: outcome.source,
      fallbackReason: outcome.fallbackReason,
      dsp: dspSummary,
      lines: outcome.lines,
      timings: StageTimings(
        decodeMs: decodeStopwatch.elapsedMilliseconds,
        dspMs: dspStopwatch.elapsedMilliseconds,
        geminiMs: geminiStopwatch.elapsedMilliseconds,
        totalMs: totalStopwatch.elapsedMilliseconds,
      ),
    );
  }

  Uint8List _decodeBase64Wav(String encoded) {
    try {
      return base64Decode(encoded);
    } on FormatException {
      throw const BadRequestException('inlineWavBase64 is not valid base64');
    }
  }

  DspSummary _runDsp({
    required Uint8List wavBytes,
    required String? masterWavBase64,
    required int? rangeStartMs,
    required int? rangeEndMs,
  }) {
    final WavData decoded;
    try {
      decoded = Wav.decode(wavBytes);
    } on FormatException catch (error) {
      throw BadRequestException('Invalid WAV payload: ${error.message}');
    }

    final mono = decoded.toMono();
    final sliced = _sliceSamples(
      mono,
      sampleRate: decoded.sampleRate,
      rangeStartMs: rangeStartMs,
      rangeEndMs: rangeEndMs,
    );
    final peaks = WaveformPeaks.fromSamples(sliced, sampleRate: decoded.sampleRate);
    final onsets = OnsetDetector.detect(peaks);

    double? alignmentOffsetMs;
    double? alignmentConfidence;
    if (masterWavBase64 != null) {
      final masterBytes = _decodeBase64Wav(masterWavBase64);
      final WavData masterDecoded;
      try {
        masterDecoded = Wav.decode(masterBytes);
      } on FormatException catch (error) {
        throw BadRequestException('Invalid masterWavBase64 payload: ${error.message}');
      }
      if (masterDecoded.sampleRate != decoded.sampleRate) {
        throw BadRequestException(
          'masterWavBase64 sampleRate (${masterDecoded.sampleRate} Hz) must match take sampleRate (${decoded.sampleRate} Hz)',
        );
      }
      final result = const Aligner().align(
        master: masterDecoded.toMono(),
        clip: mono,
        sampleRate: decoded.sampleRate,
      );
      alignmentOffsetMs = result.offsetMs;
      alignmentConfidence = result.confidence;
    }

    return DspSummary(
      durationMs: (sliced.length * 1000) ~/ decoded.sampleRate,
      sampleRate: decoded.sampleRate,
      bucketMs: peaks.bucketMs,
      bucketCount: peaks.values.length,
      onsetsMs: onsets,
      alignmentOffsetMs: alignmentOffsetMs,
      alignmentConfidence: alignmentConfidence,
    );
  }

  static Float64List _sliceSamples(
    Float64List samples, {
    required int sampleRate,
    required int? rangeStartMs,
    required int? rangeEndMs,
  }) {
    if (rangeStartMs == null && rangeEndMs == null) return samples;
    final start = ((rangeStartMs ?? 0) * sampleRate ~/ 1000).clamp(0, samples.length);
    final end = (rangeEndMs == null ? samples.length : (rangeEndMs * sampleRate ~/ 1000)).clamp(start, samples.length);
    return Float64List.sublistView(samples, start, end);
  }

  Future<_TranscriptionOutcome> _transcribeWithCircuitBreaker({
    required String cacheKey,
    required Uint8List? inlineWavBytes,
    required String? gcsUri,
  }) async {
    final GeminiTranscriptionResult reply;
    try {
      final Future<GeminiTranscriptionResult> call;
      if (gcsUri != null) {
        call = _geminiClient.transcribeGcsUri(gcsUri);
      } else if (inlineWavBytes != null) {
        call = _geminiClient.transcribeInline(inlineWavBytes);
      } else {
        throw const BadRequestException('No audio source supplied');
      }
      reply = await call.timeout(config.requestTimeout);
    } on TimeoutException {
      return _fallback(
        cacheKey,
        'Gemini did not answer within ${config.requestTimeout.inMilliseconds} ms',
      );
    } on VertexAiHttpException catch (error) {
      return _fallback(cacheKey, 'Vertex AI returned HTTP ${error.statusCode}');
    } on SocketException {
      return _fallback(cacheKey, 'Network unreachable while calling Vertex AI');
    } on Object catch (error) {
      return _fallback(cacheKey, 'Transcription fallback triggered (${error.runtimeType})');
    }

    if (reply.lines.isEmpty) {
      return _fallback(cacheKey, 'Gemini returned no sung lines');
    }

    if (_replayCache.length >= _maxReplayEntries && !_replayCache.containsKey(cacheKey)) {
      _replayCache.remove(_replayCache.keys.first);
    }
    _replayCache[cacheKey] = reply.lines;
    return _TranscriptionOutcome(lines: reply.lines, source: reply.source);
  }

  _TranscriptionOutcome _fallback(String cacheKey, String reason) {
    final cached = _replayCache[cacheKey] ?? const <TranscribedLine>[];
    return _TranscriptionOutcome(
      lines: cached,
      source: TranscriptionSource.fallback,
      fallbackReason: reason,
    );
  }
}

class _TranscriptionOutcome {
  const _TranscriptionOutcome({
    required this.lines,
    required this.source,
    this.fallbackReason,
  });

  final List<TranscribedLine> lines;
  final TranscriptionSource source;
  final String? fallbackReason;
}
