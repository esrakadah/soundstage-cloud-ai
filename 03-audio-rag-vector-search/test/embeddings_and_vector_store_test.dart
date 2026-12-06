import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:soundstage_audio_rag/soundstage_audio_rag.dart';
import 'package:test/test.dart';

void main() {
  group('DeterministicHashEmbeddingClient & InMemoryVectorStore', () {
    test('produces unit L2 vectors and ranks matching studio chunks first', () async {
      const embedder = DeterministicHashEmbeddingClient();
      final store = InMemoryVectorStore();
      final dataset = buildGoldenStudioDataset();

      final indexed = <IndexedStudioChunk>[];
      for (final chunk in dataset) {
        final vector = await embedder.embed(chunk.toEmbeddingText());
        indexed.add(IndexedStudioChunk(chunk: chunk, embedding: vector));
      }
      await store.upsertAll(indexed);

      expect(store.count, dataset.length);
      final queryVec = await embedder.embed('ferry horns Bosphorus winter rain', taskType: 'RETRIEVAL_QUERY');
      final results = await store.search(queryEmbedding: queryVec);

      expect(results.first.chunk.chunkId, 's2-take1-verse');
      expect(results.first.score, greaterThan(0.2));
    });

    test('applies sessionId, section, and minConfidence filters before ranking', () async {
      const embedder = DeterministicHashEmbeddingClient();
      final store = InMemoryVectorStore();
      for (final chunk in buildGoldenStudioDataset()) {
        await store.upsertAll([
          IndexedStudioChunk(chunk: chunk, embedding: await embedder.embed(chunk.toEmbeddingText())),
        ]);
      }

      final queryVec = await embedder.embed('Midnight streets humming low');
      final highConfidenceOnly = await store.search(
        queryEmbedding: queryVec,
        sessionId: 'session-berlin',
        section: 'verse',
        minConfidence: 0.9,
      );

      expect(highConfidenceOnly.length, 1);
      expect(highConfidenceOnly.single.chunk.chunkId, 's1-take2-verse');
    });
  });

  group('VertexAiEmbeddingClient & FirestoreVectorStore REST wire format', () {
    test('sends Vertex AI predict request with task_type and outputDimensionality', () async {
      late http.Request captured;
      final mockHttp = MockClient((request) async {
        captured = request;
        return http.Response(
          jsonEncode({
            'predictions': [
              {
                'embeddings': {
                  'values': [0.1, 0.2, 0.3],
                },
              },
            ],
          }),
          200,
        );
      });

      final client = VertexAiEmbeddingClient(
        projectId: 'my-gcp-project',
        region: 'europe-west3',
        dimensions: 3,
        httpClient: mockHttp,
        tokenProvider: () async => 'oauth-token',
      );

      final vector = await client.embed('vocal chorus take', taskType: 'RETRIEVAL_QUERY');
      expect(vector, [0.1, 0.2, 0.3]);
      expect(
        captured.url.toString(),
        'https://europe-west3-aiplatform.googleapis.com/v1/projects/my-gcp-project/'
        'locations/europe-west3/publishers/google/models/text-embedding-004:predict',
      );
      final body = jsonDecode(captured.body) as Map<String, Object?>;
      expect(body['parameters'], {'outputDimensionality': 3});
    });

    test('upserts and queries Firestore Vector Search runQuery with findNearest COSINE', () async {
      late Map<String, Object?> capturedRunQuery;
      final mockHttp = MockClient((request) async {
        if (request.method == 'PATCH') {
          return http.Response('{"name":"projects/p/databases/(default)/documents/soundstage_chunks/c1"}', 200);
        }
        capturedRunQuery = jsonDecode(request.body) as Map<String, Object?>;
        return http.Response(
          jsonEncode([
            {
              'document': {
                'fields': {
                  'chunkId': {'stringValue': 's2-take2-chorus'},
                  'sessionId': {'stringValue': 'session-istanbul'},
                  'takeId': {'stringValue': 'take-02'},
                  'section': {'stringValue': 'chorus'},
                  'startMs': {'integerValue': '31800'},
                  'endMs': {'integerValue': '40600'},
                  'offsetMs': {'doubleValue': -240.5},
                  'confidence': {'doubleValue': 0.95},
                  'transcript': {'stringValue': 'Silver waves reflect the neon stage skyline tonight'},
                  'vocalCue': {'stringValue': 'High-energy stadium chorus'},
                  'vector_distance': {'doubleValue': 0.12},
                },
              },
            },
          ]),
          200,
        );
      });

      final store = FirestoreVectorStore(
        projectId: 'my-gcp-project',
        httpClient: mockHttp,
        tokenProvider: () async => 'fs-token',
      );

      final chunk = buildGoldenStudioDataset().firstWhere((item) => item.chunkId == 's2-take2-chorus');
      final upserted = await store.upsertAll([
        IndexedStudioChunk(chunk: chunk, embedding: [0.5, 0.5]),
      ]);
      expect(upserted, 1);

      final hits = await store.search(
        queryEmbedding: [0.5, 0.5],
        sessionId: 'session-istanbul',
        section: 'chorus',
        limit: 2,
      );

      expect(hits.single.chunk.takeId, 'take-02');
      expect(hits.single.score, closeTo(0.88, 1e-6));
      final structured = capturedRunQuery['structuredQuery']! as Map<String, Object?>;
      final findNearest = structured['findNearest']! as Map<String, Object?>;
      expect(findNearest['distanceMeasure'], 'COSINE');
      expect(findNearest['limit'], 2);
    });
  });
}
