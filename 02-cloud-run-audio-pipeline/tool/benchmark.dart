import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:soundstage_cloud_run_pipeline/soundstage_cloud_run_pipeline.dart';
import 'package:soundstage_dsp_alignment/soundstage_dsp_alignment.dart';

Future<void> main(List<String> args) async {
  final parsed = _Args.parse(args);
  final client = http.Client();
  try {
    final headers = <String, String>{
      'Content-Type': 'application/json',
      if (parsed.bearerToken != null) 'Authorization': 'Bearer ${parsed.bearerToken}',
    };

    final wavBytes = _buildSyntheticVocalWav(sampleRate: 16000, seconds: 6);
    final analyzeBody = jsonEncode({
      'sessionId': 'bench-session-01',
      'takeId': 'take-01',
      'inlineWavBase64': base64Encode(wavBytes),
    });

    final healthFirstMs = await _measureGet(client, parsed.baseUri.resolve('/health'), headers);
    final analyzeFirstMs = await _measurePost(client, parsed.baseUri.resolve('/v1/analyze'), headers, analyzeBody);

    final warmLatencies = <double>[];
    final totalWatch = Stopwatch()..start();
    var completed = 0;

    Future<void> worker() async {
      while (true) {
        final index = completed;
        if (index >= parsed.requests) return;
        completed = index + 1;
        final ms = await _measurePost(client, parsed.baseUri.resolve('/v1/analyze'), headers, analyzeBody);
        warmLatencies.add(ms);
      }
    }

    await Future.wait(List.generate(parsed.concurrency, (_) => worker()));
    totalWatch.stop();

    final stats = BenchmarkStats.fromLatencies(
      warmLatencies,
      totalElapsedMs: totalWatch.elapsedMicroseconds / 1000.0,
    );
    final estCostUsd = estimateCostPer1000Tracks(
      avgDurationSeconds: stats.meanMs / 1000.0,
      vcpu: 1,
      memoryGiB: 0.5,
      concurrency: parsed.concurrency,
    );

    stdout.writeln('| Metric | Value |');
    stdout.writeln('|---|---|');
    stdout.writeln('| Target URL | `${parsed.baseUri}` |');
    stdout.writeln('| Synthetic WAV size (6s @ 16 kHz mono) | `${wavBytes.length}` bytes |');
    stdout.writeln('| First `/health` request | `${healthFirstMs.toStringAsFixed(2)}` ms |');
    stdout.writeln('| First `/v1/analyze` request | `${analyzeFirstMs.toStringAsFixed(2)}` ms |');
    stdout.writeln('| Warm requests / concurrency | `${stats.count}` / `${parsed.concurrency}` |');
    stdout.writeln(
      '| Warm p50 / p95 / p99 | `${stats.p50Ms.toStringAsFixed(2)}` / `${stats.p95Ms.toStringAsFixed(2)}` / `${stats.p99Ms.toStringAsFixed(2)}` ms |',
    );
    stdout.writeln('| Throughput | `${stats.requestsPerSecond.toStringAsFixed(2)}` req/s |');
    stdout.writeln('| Estimated Cloud Run compute / 1k tracks | `\$${estCostUsd.toStringAsFixed(4)}` |');

    if (parsed.outJsonPath != null) {
      final report = {
        'targetUrl': parsed.baseUri.toString(),
        'wavBytes': wavBytes.length,
        'concurrency': parsed.concurrency,
        'healthFirstMs': _round2(healthFirstMs),
        'analyzeFirstMs': _round2(analyzeFirstMs),
        'warm': stats.toJson(),
        'estimatedCloudRunComputePer1000TracksUsd': double.parse(estCostUsd.toStringAsFixed(6)),
      };
      await File(parsed.outJsonPath!).writeAsString('${const JsonEncoder.withIndent('  ').convert(report)}\n');
    }
  } finally {
    client.close();
  }
}

double _round2(double value) => (value * 100).roundToDouble() / 100;

Future<double> _measureGet(http.Client client, Uri uri, Map<String, String> headers) async {
  final watch = Stopwatch()..start();
  final response = await client.get(uri, headers: headers);
  watch.stop();
  if (response.statusCode != 200) {
    throw HttpException('GET $uri failed with ${response.statusCode}: ${response.body}');
  }
  return watch.elapsedMicroseconds / 1000.0;
}

Future<double> _measurePost(http.Client client, Uri uri, Map<String, String> headers, String body) async {
  final watch = Stopwatch()..start();
  final response = await client.post(uri, headers: headers, body: body);
  watch.stop();
  if (response.statusCode != 200) {
    throw HttpException('POST $uri failed with ${response.statusCode}: ${response.body}');
  }
  return watch.elapsedMicroseconds / 1000.0;
}

Uint8List _buildSyntheticVocalWav({required int sampleRate, required int seconds}) {
  final sampleCount = sampleRate * seconds;
  final samples = Float64List(sampleCount);
  for (var index = 0; index < sampleCount; index++) {
    final second = index / sampleRate;
    final inPhrase = (second >= 0.5 && second <= 1.8) || (second >= 2.6 && second <= 4.2);
    final amplitude = inPhrase ? 0.75 : 0.02;
    samples[index] = amplitude * math.sin(2 * math.pi * 220 * second);
  }
  return Wav.encode16(samples, sampleRate);
}

class _Args {
  const _Args({
    required this.baseUri,
    required this.requests,
    required this.concurrency,
    this.bearerToken,
    this.outJsonPath,
  });

  factory _Args.parse(List<String> args) {
    var url = 'http://127.0.0.1:8080';
    var requests = 30;
    var concurrency = 4;
    String? bearerToken;
    String? outJsonPath;

    for (var index = 0; index < args.length; index++) {
      final flag = args[index];
      if (flag == '--url' && index + 1 < args.length) {
        url = args[++index];
      } else if (flag == '--requests' && index + 1 < args.length) {
        requests = int.parse(args[++index]);
      } else if (flag == '--concurrency' && index + 1 < args.length) {
        concurrency = int.parse(args[++index]);
      } else if (flag == '--bearer-token' && index + 1 < args.length) {
        bearerToken = args[++index];
      } else if (flag == '--out-json' && index + 1 < args.length) {
        outJsonPath = args[++index];
      }
    }
    return _Args(
      baseUri: Uri.parse(url),
      requests: requests,
      concurrency: concurrency,
      bearerToken: bearerToken,
      outJsonPath: outJsonPath,
    );
  }

  final Uri baseUri;
  final int requests;
  final int concurrency;
  final String? bearerToken;
  final String? outJsonPath;
}
