import 'dart:convert';
import 'dart:io';

import 'package:soundstage_audio_rag/soundstage_audio_rag.dart';

Future<void> main(List<String> args) async {
  final strict = args.contains('--strict');
  final pipeline = AudioRagPipeline(
    embeddings: const DeterministicHashEmbeddingClient(),
    vectorStore: InMemoryVectorStore(),
    synthesizer: const DeterministicGroundedSynthesizer(),
  );

  final summary = await runRagEvaluation(pipeline);

  stdout.writeln('| Metric | Measured | Threshold |');
  stdout.writeln('|---|---|---|');
  stdout.writeln('| Golden eval cases | `${summary.totalCases}` | `12` |');
  stdout.writeln('| Recall@1 | `${(summary.recallAt1 * 100).toStringAsFixed(1)}%` | `>= 75.0%` |');
  stdout.writeln('| Recall@3 | `${(summary.recallAt3 * 100).toStringAsFixed(1)}%` | `>= 90.0%` |');
  stdout.writeln('| MRR | `${summary.mrr.toStringAsFixed(3)}` | `>= 0.800` |');
  stdout.writeln('| Filter & intent accuracy | `${(summary.filterAccuracy * 100).toStringAsFixed(1)}%` | `100.0%` |');
  stdout.writeln(
    '| Hallucinated citation rate | `${(summary.hallucinatedCitationRate * 100).toStringAsFixed(1)}%` | `0.0%` |',
  );

  if (summary.failures.isNotEmpty) {
    stderr.writeln('Eval failures:');
    for (final failure in summary.failures) {
      stderr.writeln('  - $failure');
    }
  }

  final outIndex = args.indexOf('--out-json');
  if (outIndex >= 0 && outIndex + 1 < args.length) {
    await File(args[outIndex + 1]).writeAsString('${const JsonEncoder.withIndent('  ').convert(summary.toJson())}\n');
  }

  if (strict && !summary.passesStrict()) {
    exitCode = 1;
  }
}
