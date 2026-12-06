import 'dart:convert';

import 'package:shelf/shelf.dart';
import 'package:soundstage_audio_rag/soundstage_audio_rag.dart';
import 'package:test/test.dart';

void main() {
  group('Stage 3 RAG Router', () {
    test('indexes studio chunks via POST /v1/sessions/index and answers POST /v1/rag/query', () async {
      final pipeline = AudioRagPipeline(
        embeddings: const DeterministicHashEmbeddingClient(),
        vectorStore: InMemoryVectorStore(),
        synthesizer: const DeterministicGroundedSynthesizer(),
      );

      final handler = buildRagHandler(
        pipeline: pipeline,
        region: 'europe-west3',
        vectorStoreName: 'in_memory_cosine',
      );

      final health = await handler(Request('GET', Uri.parse('http://localhost/health')));
      expect(health.statusCode, 200);
      final healthJson = jsonDecode(await health.readAsString()) as Map<String, Object?>;
      expect(healthJson['service'], 'soundstage-audio-rag');

      final indexResponse = await handler(
        Request(
          'POST',
          Uri.parse('http://localhost/v1/sessions/index'),
          body: jsonEncode({
            'chunks': buildGoldenStudioDataset().map((chunk) => chunk.toJson()).toList(),
          }),
        ),
      );
      expect(indexResponse.statusCode, 200);
      final indexJson = jsonDecode(await indexResponse.readAsString()) as Map<String, Object?>;
      expect(indexJson['indexedCount'], 12);

      final queryResponse = await handler(
        Request(
          'POST',
          Uri.parse('http://localhost/v1/rag/query'),
          body: jsonEncode({
            'query': 'Find the lyric words about ferry horns across Bosphorus winter rain',
            'topK': 3,
          }),
        ),
      );
      expect(queryResponse.statusCode, 200);
      final queryJson = jsonDecode(await queryResponse.readAsString()) as Map<String, Object?>;
      expect(queryJson['citationAuditPassed'], isTrue);
      expect((queryJson['citations']! as List<Object?>).isNotEmpty, isTrue);
      expect(queryJson['recommendation'], contains('take-01'));
    });

    test('returns 400 on invalid index or query payloads', () async {
      final pipeline = AudioRagPipeline(
        embeddings: const DeterministicHashEmbeddingClient(),
        vectorStore: InMemoryVectorStore(),
        synthesizer: const DeterministicGroundedSynthesizer(),
      );
      final handler = buildRagHandler(
        pipeline: pipeline,
        region: 'europe-west3',
        vectorStoreName: 'in_memory_cosine',
      );

      final badIndex = await handler(
        Request('POST', Uri.parse('http://localhost/v1/sessions/index'), body: jsonEncode({'chunks': <Object?>[]})),
      );
      expect(badIndex.statusCode, 400);

      final badQuery = await handler(
        Request('POST', Uri.parse('http://localhost/v1/rag/query'), body: jsonEncode({'query': '   '})),
      );
      expect(badQuery.statusCode, 400);
    });
  });
}
