import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:shelf/shelf.dart';
import 'package:soundstage_cloud_run_pipeline/soundstage_cloud_run_pipeline.dart';
import 'package:soundstage_dsp_alignment/soundstage_dsp_alignment.dart';
import 'package:test/test.dart';

Uint8List _syntheticWav({int sampleRate = 8000, int seconds = 3, int onsetMs = 600}) {
  final count = sampleRate * seconds;
  final samples = Float64List(count);
  for (var index = 0; index < count; index++) {
    final ms = (index * 1000) / sampleRate;
    final amplitude = (ms >= onsetMs && ms <= onsetMs + 800) ? 0.8 : 0.02;
    samples[index] = amplitude * math.sin(2 * math.pi * 220 * (index / sampleRate));
  }
  return Wav.encode16(samples, sampleRate);
}

class _FailingClient implements GeminiAudioClient {
  _FailingClient(this.errorToThrow);

  final Exception errorToThrow;

  @override
  Future<GeminiTranscriptionResult> transcribeGcsUri(String gcsUri, {String mimeType = 'audio/wav'}) async {
    throw errorToThrow;
  }

  @override
  Future<GeminiTranscriptionResult> transcribeInline(Uint8List wavBytes) async {
    throw errorToThrow;
  }
}

class _SlowClient implements GeminiAudioClient {
  const _SlowClient();

  @override
  Future<GeminiTranscriptionResult> transcribeGcsUri(String gcsUri, {String mimeType = 'audio/wav'}) =>
      Future<GeminiTranscriptionResult>.delayed(
        const Duration(milliseconds: 250),
        () => const GeminiTranscriptionResult(lines: [], source: TranscriptionSource.model),
      );

  @override
  Future<GeminiTranscriptionResult> transcribeInline(Uint8List wavBytes) => transcribeGcsUri('');
}

class _SuccessThenFailClient implements GeminiAudioClient {
  int _calls = 0;

  @override
  Future<GeminiTranscriptionResult> transcribeInline(Uint8List wavBytes) async {
    _calls++;
    if (_calls == 1) {
      return const GeminiTranscriptionResult(
        lines: [TranscribedLine(text: 'First verified line', section: LyricSection.verse, confidence: 0.95)],
        source: TranscriptionSource.model,
      );
    }
    throw const SocketException('Network down');
  }

  @override
  Future<GeminiTranscriptionResult> transcribeGcsUri(String gcsUri, {String mimeType = 'audio/wav'}) =>
      transcribeInline(Uint8List(0));
}

void main() {
  group('AudioPipelineService & Router', () {
    test('GET /health returns 200 with region and limits', () async {
      const config = PipelineConfig();
      final handler = buildPipelineHandler(
        config: config,
        pipelineService: AudioPipelineService(config: config, geminiClient: const MockGeminiAudioClient()),
        signedUploadService: SignedUploadService(bucket: ''),
      );

      final response = await handler(Request('GET', Uri.parse('http://localhost/health')));
      expect(response.statusCode, 200);
      final body = jsonDecode(await response.readAsString()) as Map<String, Object?>;
      expect(body['status'], 'ok');
      expect(body['region'], 'europe-west3');
      expect(body['maxInlineWavBytes'], PipelineConfig.defaultMaxInlineWavBytes);
    });

    test('POST /v1/analyze runs DSP peaks + onsets + mock Gemini and returns timings', () async {
      const config = PipelineConfig();
      final handler = buildPipelineHandler(
        config: config,
        pipelineService: AudioPipelineService(config: config, geminiClient: const MockGeminiAudioClient()),
        signedUploadService: SignedUploadService(bucket: ''),
      );

      final wav = _syntheticWav();
      final response = await handler(
        Request(
          'POST',
          Uri.parse('http://localhost/v1/analyze'),
          body: jsonEncode({
            'sessionId': 's-01',
            'takeId': 't-01',
            'inlineWavBase64': base64Encode(wav),
          }),
        ),
      );

      expect(response.statusCode, 200);
      final body = jsonDecode(await response.readAsString()) as Map<String, Object?>;
      expect(body['ingestionMode'], 'inline_base64');
      expect(body['source'], 'mock');
      final dsp = body['dsp']! as Map<String, Object?>;
      expect(dsp['sampleRate'], 8000);
      expect(dsp['bucketMs'], 20);
      expect(dsp['onsetsMs'], contains(600));
      expect((body['lines']! as List<Object?>).length, 2);
    });

    test('POST /v1/analyze returns HTTP 413 when inline WAV exceeds maxInlineWavBytes', () async {
      const config = PipelineConfig(maxInlineWavBytes: 128);
      final handler = buildPipelineHandler(
        config: config,
        pipelineService: AudioPipelineService(config: config, geminiClient: const MockGeminiAudioClient()),
        signedUploadService: SignedUploadService(bucket: ''),
      );

      final response = await handler(
        Request(
          'POST',
          Uri.parse('http://localhost/v1/analyze'),
          body: jsonEncode({
            'sessionId': 's-01',
            'takeId': 't-01',
            'inlineWavBase64': base64Encode(Uint8List(256)),
          }),
        ),
      );

      expect(response.statusCode, 413);
      final body = jsonDecode(await response.readAsString()) as Map<String, Object?>;
      expect(body['nextStep'], 'POST /v1/uploads/sign');
    });

    test('circuit breaker handles timeout and SocketException and replays cached lines explicitly', () async {
      const fastTimeoutConfig = PipelineConfig(requestTimeout: Duration(milliseconds: 25));
      final timedOutPipeline = AudioPipelineService(
        config: fastTimeoutConfig,
        geminiClient: const _SlowClient(),
      );

      final timeoutResult = await timedOutPipeline.analyze(
        const AnalyzeRequest(
          sessionId: 's-timeout',
          takeId: 't-1',
          gcsUri: 'gs://bucket/stems/s-timeout/t-1.wav',
        ),
      );
      expect(timeoutResult.source, TranscriptionSource.fallback);
      expect(timeoutResult.fallbackReason, contains('25 ms'));
      expect(timeoutResult.lines, isEmpty);

      final socketPipeline = AudioPipelineService(
        config: const PipelineConfig(),
        geminiClient: _SuccessThenFailClient(),
      );
      final wavBase64 = base64Encode(_syntheticWav());

      final first = await socketPipeline.analyze(
        AnalyzeRequest(sessionId: 's-cache', takeId: 't-1', inlineWavBase64: wavBase64),
      );
      expect(first.source, TranscriptionSource.model);
      expect(first.lines.single.text, 'First verified line');

      final second = await socketPipeline.analyze(
        AnalyzeRequest(sessionId: 's-cache', takeId: 't-1', inlineWavBase64: wavBase64),
      );
      expect(second.source, TranscriptionSource.fallback);
      expect(second.fallbackReason, 'Network unreachable while calling Vertex AI');
      expect(second.lines.single.text, 'First verified line');

      final httpErrorPipeline = AudioPipelineService(
        config: const PipelineConfig(),
        geminiClient: _FailingClient(const VertexAiHttpException(503, 'unavailable')),
      );
      final failed = await httpErrorPipeline.analyze(
        const AnalyzeRequest(sessionId: 's-err', takeId: 't-1', gcsUri: 'gs://b/o.wav'),
      );
      expect(failed.source, TranscriptionSource.fallback);
      expect(failed.fallbackReason, 'Vertex AI returned HTTP 503');
    });

    test('POST /v1/uploads/sign returns 200 for valid WAV metadata and 400 on invalid body', () async {
      const config = PipelineConfig();
      final handler = buildPipelineHandler(
        config: config,
        pipelineService: AudioPipelineService(config: config, geminiClient: const MockGeminiAudioClient()),
        signedUploadService: SignedUploadService(bucket: ''),
      );

      final valid = await handler(
        Request(
          'POST',
          Uri.parse('http://localhost/v1/uploads/sign'),
          body: jsonEncode({
            'sessionId': 's-02',
            'takeId': 't-02',
            'contentType': 'audio/wav',
            'sizeBytes': 16000000,
          }),
        ),
      );
      expect(valid.statusCode, 200);

      final invalid = await handler(
        Request('POST', Uri.parse('http://localhost/v1/uploads/sign'), body: '{not json'),
      );
      expect(invalid.statusCode, 400);
    });
  });
}
