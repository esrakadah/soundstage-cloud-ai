import 'package:soundstage_audio_rag/soundstage_audio_rag.dart';
import 'package:test/test.dart';

void main() {
  group('Golden Audio RAG Eval Suite', () {
    test('passes strict Recall@3 >= 90%, 100% filter accuracy, and 0% hallucinated citations', () async {
      final pipeline = AudioRagPipeline(
        embeddings: const DeterministicHashEmbeddingClient(),
        vectorStore: InMemoryVectorStore(),
        synthesizer: const DeterministicGroundedSynthesizer(),
      );

      final summary = await runRagEvaluation(pipeline);

      expect(summary.totalCases, 12);
      expect(summary.failures, isEmpty);
      expect(summary.recallAt3, greaterThanOrEqualTo(0.90));
      expect(summary.filterAccuracy, 1.0);
      expect(summary.hallucinatedCitationRate, 0.0);
      expect(summary.passesStrict(), isTrue);
    });
  });
}
