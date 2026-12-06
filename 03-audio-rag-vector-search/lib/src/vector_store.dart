import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:soundstage_audio_rag/src/embeddings.dart';
import 'package:soundstage_audio_rag/src/models.dart';

/// Vector-indexed studio chunk combined with its dense embedding.
class IndexedStudioChunk {
  const IndexedStudioChunk({required this.chunk, required this.embedding});

  final StudioChunk chunk;
  final List<double> embedding;
}

/// Persistence & ANN/exact cosine retrieval contract for SoundStage RAG.
abstract interface class VectorStore {
  Future<int> upsertAll(List<IndexedStudioChunk> items);

  Future<List<RetrievedChunk>> search({
    required List<double> queryEmbedding,
    String? sessionId,
    String? section,
    double? minConfidence,
    int limit = 3,
  });
}

/// Fast in-memory exact cosine vector store with metadata pre-filtering.
class InMemoryVectorStore implements VectorStore {
  final Map<String, IndexedStudioChunk> _items = {};

  int get count => _items.length;

  @override
  Future<int> upsertAll(List<IndexedStudioChunk> items) async {
    for (final item in items) {
      _items[item.chunk.chunkId] = item;
    }
    return items.length;
  }

  @override
  Future<List<RetrievedChunk>> search({
    required List<double> queryEmbedding,
    String? sessionId,
    String? section,
    double? minConfidence,
    int limit = 3,
  }) async {
    final scored = <RetrievedChunk>[];
    for (final entry in _items.values) {
      final chunk = entry.chunk;
      if (sessionId != null && chunk.sessionId != sessionId) continue;
      if (section != null && chunk.section != section) continue;
      if (minConfidence != null && chunk.confidence < minConfidence) continue;

      final score = DeterministicHashEmbeddingClient.cosineSimilarity(queryEmbedding, entry.embedding);
      scored.add(RetrievedChunk(chunk: chunk, score: score));
    }
    scored.sort((left, right) => right.score.compareTo(left.score));
    return scored.take(limit).toList();
  }
}

/// Google Cloud Firestore Vector Search client over Firestore v1 REST API.
///
/// Stores each [StudioChunk] under `<collection>/<chunkId>` with a Firestore
/// `Vector` (`__type__: __vector__`) field and executes `runQuery` with
/// `findNearest` (`COSINE`) plus composite metadata filters.
class FirestoreVectorStore implements VectorStore {
  FirestoreVectorStore({
    required this.projectId,
    this.databaseId = '(default)',
    this.collection = defaultCollection,
    http.Client? httpClient,
    RagTokenProvider? tokenProvider,
  }) : _httpClient = httpClient ?? http.Client(),
       _tokenProvider = tokenProvider;

  static const String defaultCollection = 'soundstage_chunks';

  final String projectId;
  final String databaseId;
  final String collection;
  final http.Client _httpClient;
  final RagTokenProvider? _tokenProvider;

  String get _documentsBaseUrl =>
      'https://firestore.googleapis.com/v1/projects/$projectId/databases/$databaseId/documents';

  @override
  Future<int> upsertAll(List<IndexedStudioChunk> items) async {
    if (projectId.isEmpty) {
      throw StateError('GCP_PROJECT_ID must be configured for Firestore Vector Search');
    }
    final token = await (_tokenProvider?.call() ?? VertexAiEmbeddingClient.metadataServerToken(_httpClient));
    for (final item in items) {
      final chunk = item.chunk;
      final uri = Uri.parse('$_documentsBaseUrl/$collection/${Uri.encodeComponent(chunk.chunkId)}');
      final body = {
        'fields': {
          'chunkId': {'stringValue': chunk.chunkId},
          'sessionId': {'stringValue': chunk.sessionId},
          'takeId': {'stringValue': chunk.takeId},
          'section': {'stringValue': chunk.section},
          'startMs': {'integerValue': '${chunk.startMs}'},
          'endMs': {'integerValue': '${chunk.endMs}'},
          'offsetMs': {'doubleValue': chunk.offsetMs},
          'confidence': {'doubleValue': chunk.confidence},
          'transcript': {'stringValue': chunk.transcript},
          'vocalCue': {'stringValue': chunk.vocalCue},
          'embedding': _encodeFirestoreVector(item.embedding),
        },
      };
      final response = await _httpClient.patch(
        uri,
        headers: {
          'Authorization': 'Bearer $token',
          'Content-Type': 'application/json',
        },
        body: jsonEncode(body),
      );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw StateError('Firestore upsert failed with HTTP ${response.statusCode}');
      }
    }
    return items.length;
  }

  @override
  Future<List<RetrievedChunk>> search({
    required List<double> queryEmbedding,
    String? sessionId,
    String? section,
    double? minConfidence,
    int limit = 3,
  }) async {
    if (projectId.isEmpty) {
      throw StateError('GCP_PROJECT_ID must be configured for Firestore Vector Search');
    }
    final token = await (_tokenProvider?.call() ?? VertexAiEmbeddingClient.metadataServerToken(_httpClient));
    final uri = Uri.parse('$_documentsBaseUrl:runQuery');

    final filters = <Map<String, Object?>>[
      if (sessionId != null) _fieldFilter(fieldPath: 'sessionId', op: 'EQUAL', value: {'stringValue': sessionId}),
      if (section != null) _fieldFilter(fieldPath: 'section', op: 'EQUAL', value: {'stringValue': section}),
      if (minConfidence != null)
        _fieldFilter(fieldPath: 'confidence', op: 'GREATER_THAN_OR_EQUAL', value: {'doubleValue': minConfidence}),
    ];

    final structuredQuery = <String, Object?>{
      'from': [
        {'collectionId': collection},
      ],
      if (filters.length == 1) 'where': filters.first,
      if (filters.length > 1)
        'where': {
          'compositeFilter': {
            'op': 'AND',
            'filters': filters,
          },
        },
      'findNearest': {
        'vectorField': {'fieldPath': 'embedding'},
        'queryVector': _encodeFirestoreVector(queryEmbedding),
        'distanceMeasure': 'COSINE',
        'limit': limit,
        'distanceResultField': 'vector_distance',
      },
    };

    final response = await _httpClient.post(
      uri,
      headers: {
        'Authorization': 'Bearer $token',
        'Content-Type': 'application/json',
      },
      body: jsonEncode({'structuredQuery': structuredQuery}),
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError('Firestore runQuery failed with HTTP ${response.statusCode}');
    }

    final rows = jsonDecode(response.body) as List<Object?>;
    final results = <RetrievedChunk>[];
    for (final row in rows) {
      if (row is! Map<String, Object?>) continue;
      final document = row['document'];
      if (document is! Map<String, Object?>) continue;
      final fields = document['fields'];
      if (fields is! Map<String, Object?>) continue;
      final chunk = _decodeChunk(fields);
      final distance = _readDouble(fields['vector_distance']);
      results.add(RetrievedChunk(chunk: chunk, score: (1.0 - distance).clamp(-1.0, 1.0)));
    }
    return results;
  }

  static Map<String, Object?> _encodeFirestoreVector(List<double> values) => {
    'mapValue': {
      'fields': {
        '__type__': {'stringValue': '__vector__'},
        'value': {
          'arrayValue': {
            'values': values.map((number) => {'doubleValue': number}).toList(),
          },
        },
      },
    },
  };

  static Map<String, Object?> _fieldFilter({
    required String fieldPath,
    required String op,
    required Map<String, Object?> value,
  }) => {
    'fieldFilter': {
      'field': {'fieldPath': fieldPath},
      'op': op,
      'value': value,
    },
  };

  static StudioChunk _decodeChunk(Map<String, Object?> fields) {
    return StudioChunk(
      chunkId: _readString(fields['chunkId']),
      sessionId: _readString(fields['sessionId']),
      takeId: _readString(fields['takeId']),
      section: _readString(fields['section']),
      startMs: _readInt(fields['startMs']),
      endMs: _readInt(fields['endMs']),
      offsetMs: _readDouble(fields['offsetMs']),
      confidence: _readDouble(fields['confidence']),
      transcript: _readString(fields['transcript']),
      vocalCue: _readString(fields['vocalCue']),
    );
  }

  static String _readString(Object? field) {
    if (field is Map<String, Object?> && field['stringValue'] is String) {
      return field['stringValue']! as String;
    }
    return '';
  }

  static int _readInt(Object? field) {
    if (field is! Map<String, Object?>) return 0;
    final raw = field['integerValue'];
    if (raw is String) return int.tryParse(raw) ?? 0;
    if (raw is int) return raw;
    return 0;
  }

  static double _readDouble(Object? field) {
    if (field is! Map<String, Object?>) return 0;
    final rawDouble = field['doubleValue'];
    if (rawDouble is num) return rawDouble.toDouble();
    final rawInt = field['integerValue'];
    if (rawInt is String) return double.tryParse(rawInt) ?? 0;
    return 0;
  }
}
