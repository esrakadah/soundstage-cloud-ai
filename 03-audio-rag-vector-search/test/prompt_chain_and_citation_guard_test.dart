import 'package:soundstage_audio_rag/soundstage_audio_rag.dart';
import 'package:test/test.dart';

class _FabricatingSynthesizer implements RagSynthesizer {
  @override
  String get backendName => 'fabricating_test_model';

  @override
  Future<SynthesisResult> synthesize({
    required ClassifiedQuery classified,
    required List<RetrievedChunk> retrieved,
  }) async {
    final real = retrieved.first.chunk;
    return SynthesisResult(
      recommendation: 'Use take-99 at 99999 ms',
      citations: [
        Citation(
          takeId: real.takeId,
          startMs: real.startMs,
          offsetMs: real.offsetMs,
          verbatimQuote: real.transcript,
        ),
        const Citation(
          takeId: 'take-99',
          startMs: 99999,
          offsetMs: 123,
          verbatimQuote: 'Invented lyric line that never existed',
        ),
      ],
    );
  }
}

void main() {
  group('QueryClassifier & CitationVerifier', () {
    test('classifies intent, section, session, and confidence filters', () {
      const classifier = QueryClassifier();

      final classified = classifier.classify(
        const QueryRequest(query: 'Compare high confidence chorus takes in session-berlin'),
      );

      expect(classified.intent, QueryIntent.takeComparison);
      expect(classified.sectionFilter, 'chorus');
      expect(classified.sessionIdFilter, 'session-berlin');
      expect(classified.minConfidence, 0.85);
    });

    test('flags fabricated timecodes or take IDs in invalidCitations and fails audit', () async {
      final pipeline = AudioRagPipeline(
        embeddings: const DeterministicHashEmbeddingClient(),
        vectorStore: InMemoryVectorStore(),
        synthesizer: _FabricatingSynthesizer(),
      );
      await pipeline.indexChunks(buildGoldenStudioDataset());

      final answer = await pipeline.query(
        const QueryRequest(query: 'Which chorus take has falsetto lift in session-berlin?'),
      );

      expect(answer.citationAuditPassed, isFalse);
      expect(answer.citations.length, 1);
      expect(answer.invalidCitations.length, 1);
      expect(answer.invalidCitations.single.takeId, 'take-99');
    });
  });
}
