import 'package:soundstage_cloud_run_pipeline/soundstage_cloud_run_pipeline.dart';
import 'package:test/test.dart';

void main() {
  group('BenchmarkStats & cost estimation', () {
    test('computes min, p50, p95, p99, max, and req/s accurately', () {
      final latencies = List<double>.generate(100, (index) => (index + 1).toDouble());
      final stats = BenchmarkStats.fromLatencies(latencies, totalElapsedMs: 1000);

      expect(stats.count, 100);
      expect(stats.minMs, 1.0);
      expect(stats.p50Ms, closeTo(50.5, 1e-6));
      expect(stats.p95Ms, closeTo(95.05, 1e-6));
      expect(stats.p99Ms, closeTo(99.01, 1e-6));
      expect(stats.maxMs, 100.0);
      expect(stats.requestsPerSecond, closeTo(100.0, 1e-6));
    });

    test('estimates deterministic Cloud Run compute cost per 1000 tracks', () {
      final cost = estimateCostPer1000Tracks(
        avgDurationSeconds: 0.4,
        vcpu: 1,
        memoryGiB: 0.5,
        concurrency: 4,
      );

      // activeSeconds = 0.1s per track -> 100 vCPU-sec + 50 GiB-sec + 1k req fee
      expect(cost, closeTo(0.002925, 1e-6));
    });
  });
}
