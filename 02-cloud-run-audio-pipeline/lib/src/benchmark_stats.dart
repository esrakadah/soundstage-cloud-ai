import 'dart:math' as math;

/// Summary percentiles computed from measured request latencies.
class BenchmarkStats {
  const BenchmarkStats({
    required this.count,
    required this.minMs,
    required this.p50Ms,
    required this.p95Ms,
    required this.p99Ms,
    required this.maxMs,
    required this.meanMs,
    required this.requestsPerSecond,
  });

  factory BenchmarkStats.fromLatencies(List<double> latenciesMs, {required double totalElapsedMs}) {
    if (latenciesMs.isEmpty) {
      throw ArgumentError('latenciesMs must not be empty');
    }
    final sorted = List<double>.from(latenciesMs)..sort();
    final sum = sorted.fold<double>(0, (acc, value) => acc + value);
    final effectiveElapsedMs = totalElapsedMs > 0 ? totalElapsedMs : sum;
    return BenchmarkStats(
      count: sorted.length,
      minMs: sorted.first,
      p50Ms: _percentile(sorted, 0.50),
      p95Ms: _percentile(sorted, 0.95),
      p99Ms: _percentile(sorted, 0.99),
      maxMs: sorted.last,
      meanMs: sum / sorted.length,
      requestsPerSecond: (sorted.length * 1000.0) / effectiveElapsedMs,
    );
  }

  final int count;
  final double minMs;
  final double p50Ms;
  final double p95Ms;
  final double p99Ms;
  final double maxMs;
  final double meanMs;
  final double requestsPerSecond;

  static double _percentile(List<double> sorted, double fraction) {
    if (sorted.length == 1) return sorted.first;
    final rank = (sorted.length - 1) * fraction;
    final lower = rank.floor();
    final upper = math.min(sorted.length - 1, rank.ceil());
    final weight = rank - lower;
    return sorted[lower] * (1 - weight) + sorted[upper] * weight;
  }

  Map<String, Object?> toJson() => {
    'count': count,
    'minMs': _round2(minMs),
    'p50Ms': _round2(p50Ms),
    'p95Ms': _round2(p95Ms),
    'p99Ms': _round2(p99Ms),
    'maxMs': _round2(maxMs),
    'meanMs': _round2(meanMs),
    'requestsPerSecond': _round2(requestsPerSecond),
  };

  static double _round2(double value) => (value * 100).roundToDouble() / 100;
}

/// Estimates Cloud Run request-billed compute cost per 1,000 tracks in USD
/// (excluding Gemini token fees, which vary by audio length).
///
/// Default rates use standard Cloud Run Tier-1 request-based list rates
/// (`$0.00002400` per vCPU-second, `$0.00000250` per GiB-second, `$0.40` per
/// 1M requests). Pass regional Tier-2 rates when benchmarking `europe-west3`
/// or `europe-west1` billing directly.
double estimateCostPer1000Tracks({
  required double avgDurationSeconds,
  required double vcpu,
  required double memoryGiB,
  required int concurrency,
  double vcpuSecondUsd = 0.000024,
  double gibSecondUsd = 0.0000025,
  double requestPerMillionUsd = 0.40,
}) {
  if (concurrency <= 0) {
    throw ArgumentError('concurrency must be positive');
  }
  final activeSecondsPerTrack = avgDurationSeconds / concurrency;
  final cpuCostPerTrack = activeSecondsPerTrack * vcpu * vcpuSecondUsd;
  final memCostPerTrack = activeSecondsPerTrack * memoryGiB * gibSecondUsd;
  final requestFeePerTrack = requestPerMillionUsd / 1000000.0;
  return (cpuCostPerTrack + memCostPerTrack + requestFeePerTrack) * 1000.0;
}
