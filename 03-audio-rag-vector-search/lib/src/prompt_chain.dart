import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:soundstage_audio_rag/src/embeddings.dart';
import 'package:soundstage_audio_rag/src/models.dart';
import 'package:soundstage_audio_rag/src/vector_store.dart';

/// Prompt Chain Step 1: extracts structured intent and metadata filters from a
/// natural-language studio query.
class QueryClassifier {
  const QueryClassifier();

  static final RegExp _sessionRegex = RegExp(r'\bsession[-_]?([a-z0-9-]+)\b', caseSensitive: false);
  static final RegExp _timingRegex = RegExp(r'\b(offset|offsetms|align|alignment|drift|sync|early|late)\b');
  static final RegExp _lyricRegex = RegExp(r'\b(lyric|lyrics|words|sung|line|lines)\b');
  static final RegExp _compareRegex = RegExp(r'\b(confidence|cleanest|best take|compare)\b');

  ClassifiedQuery classify(QueryRequest request) {
    final lower = request.query.toLowerCase();

    final QueryIntent intent;
    if (_timingRegex.hasMatch(lower)) {
      intent = QueryIntent.timingAudit;
    } else if (_lyricRegex.hasMatch(lower)) {
      intent = QueryIntent.lyricLookup;
    } else if (_compareRegex.hasMatch(lower)) {
      intent = QueryIntent.takeComparison;
    } else {
      intent = QueryIntent.sectionReview;
    }

    var sectionFilter = request.section;
    if (sectionFilter == null) {
      if (lower.contains('pre-chorus') || lower.contains('prechorus')) {
        sectionFilter = 'prechorus';
      } else if (lower.contains('chorus')) {
        sectionFilter = 'chorus';
      } else if (lower.contains('verse')) {
        sectionFilter = 'verse';
      } else if (lower.contains('bridge')) {
        sectionFilter = 'bridge';
      } else if (lower.contains('outro')) {
        sectionFilter = 'outro';
      }
    }

    var sessionFilter = request.sessionId;
    if (sessionFilter == null) {
      final match = _sessionRegex.firstMatch(request.query);
      if (match != null) {
        sessionFilter = 'session-${match.group(1)!.toLowerCase()}';
      }
    }

    var minConfidence = request.minConfidence;
    if (minConfidence == null && (lower.contains('high confidence') || lower.contains('cleanest'))) {
      minConfidence = 0.85;
    }

    return ClassifiedQuery(
      intent: intent,
      normalizedQuery: request.query.trim(),
      sessionIdFilter: sessionFilter,
      sectionFilter: sectionFilter,
      minConfidence: minConfidence,
    );
  }
}

/// Prompt Chain Step 2: embeds the classified query and runs filtered cosine
/// search against [VectorStore].
class HybridRetriever {
  const HybridRetriever({required this.embeddings, required this.vectorStore});

  final EmbeddingClient embeddings;
  final VectorStore vectorStore;

  Future<List<RetrievedChunk>> retrieve(ClassifiedQuery classified, {int topK = 3}) async {
    final queryVector = await embeddings.embed(classified.normalizedQuery, taskType: 'RETRIEVAL_QUERY');
    final filtered = await vectorStore.search(
      queryEmbedding: queryVector,
      sessionId: classified.sessionIdFilter,
      section: classified.sectionFilter,
      minConfidence: classified.minConfidence,
      limit: topK,
    );
    if (filtered.isNotEmpty) return filtered;

    // Relax confidence floor if strict metadata filters returned empty, while keeping session/section pins.
    if (classified.minConfidence != null) {
      return vectorStore.search(
        queryEmbedding: queryVector,
        sessionId: classified.sessionIdFilter,
        section: classified.sectionFilter,
        limit: topK,
      );
    }
    return filtered;
  }
}

/// Synthesizes a recommendation grounded exclusively in retrieved studio chunks.
class SynthesisResult {
  const SynthesisResult({required this.recommendation, required this.citations});

  final String recommendation;
  final List<Citation> citations;
}

abstract interface class RagSynthesizer {
  String get backendName;

  Future<SynthesisResult> synthesize({
    required ClassifiedQuery classified,
    required List<RetrievedChunk> retrieved,
  });
}

/// Regional EU Vertex AI Gemini synthesizer enforcing verbatim JSON citations.
class VertexAiRagSynthesizer implements RagSynthesizer {
  VertexAiRagSynthesizer({
    required this.projectId,
    required this.region,
    this.modelId = defaultModelId,
    http.Client? httpClient,
    RagTokenProvider? tokenProvider,
  }) : _httpClient = httpClient ?? http.Client(),
       _tokenProvider = tokenProvider;

  static const String defaultModelId = 'gemini-3.8-flash';

  final String projectId;
  final String region;
  final String modelId;
  final http.Client _httpClient;
  final RagTokenProvider? _tokenProvider;

  @override
  String get backendName => 'vertex_ai';

  Uri get endpointUri => Uri.parse(
    'https://$region-aiplatform.googleapis.com/v1/projects/$projectId/locations/$region/'
    'publishers/google/models/$modelId:generateContent',
  );

  @override
  Future<SynthesisResult> synthesize({
    required ClassifiedQuery classified,
    required List<RetrievedChunk> retrieved,
  }) async {
    if (retrieved.isEmpty) {
      return const SynthesisResult(
        recommendation: 'No matching studio takes matched the query and metadata filters.',
        citations: [],
      );
    }
    if (projectId.isEmpty) {
      throw StateError('GCP_PROJECT_ID must be configured for Vertex AI RAG synthesis');
    }

    final token = await (_tokenProvider?.call() ?? VertexAiEmbeddingClient.metadataServerToken(_httpClient));
    final contextJson = jsonEncode(retrieved.map((item) => item.chunk.toJson()).toList());

    final payload = {
      'systemInstruction': {
        'parts': const [
          {
            'text':
                'You are a SoundStage studio assistant. Answer the query using ONLY the retrieved JSON chunks. '
                'Every claim must include a citation matching the exact takeId, startMs, offsetMs, and a verbatimQuote '
                'copied from transcript or vocalCue. Never invent timecodes or take IDs.',
          },
        ],
      },
      'contents': [
        {
          'role': 'user',
          'parts': [
            {
              'text':
                  'Intent: ${classified.intent.wireValue}\n'
                  'Query: ${classified.normalizedQuery}\n'
                  'Retrieved Chunks:\n$contextJson',
            },
          ],
        },
      ],
      'generationConfig': {
        'responseMimeType': 'application/json',
        'responseSchema': {
          'type': 'OBJECT',
          'required': const ['recommendation', 'citations'],
          'properties': {
            'recommendation': {'type': 'STRING'},
            'citations': {
              'type': 'ARRAY',
              'items': {
                'type': 'OBJECT',
                'required': const ['takeId', 'startMs', 'offsetMs', 'verbatimQuote'],
                'properties': {
                  'takeId': {'type': 'STRING'},
                  'startMs': {'type': 'INTEGER'},
                  'offsetMs': {'type': 'NUMBER'},
                  'verbatimQuote': {'type': 'STRING'},
                },
              },
            },
          },
        },
      },
    };

    final response = await _httpClient.post(
      endpointUri,
      headers: {
        'Authorization': 'Bearer $token',
        'Content-Type': 'application/json',
      },
      body: jsonEncode(payload),
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError('Vertex AI RAG synthesis failed with HTTP ${response.statusCode}');
    }
    final decoded = jsonDecode(response.body) as Map<String, Object?>;
    final rawText = _extractCandidateText(decoded);
    if (rawText == null) {
      throw const FormatException('Vertex AI returned empty RAG synthesis');
    }
    final parsed = jsonDecode(rawText) as Map<String, Object?>;
    final recommendation = (parsed['recommendation'] as String? ?? '').trim();
    final rawCitations = parsed['citations'] as List<Object?>? ?? const [];
    final citations = rawCitations.whereType<Map<String, Object?>>().map(Citation.fromJson).toList();
    return SynthesisResult(recommendation: recommendation, citations: citations);
  }

  static String? _extractCandidateText(Map<String, Object?> responseJson) {
    final candidates = responseJson['candidates'];
    if (candidates is! List || candidates.isEmpty) return null;
    final first = candidates.first;
    if (first is! Map<String, Object?>) return null;
    final content = first['content'];
    if (content is! Map<String, Object?>) return null;
    final parts = content['parts'];
    if (parts is! List) return null;
    for (final part in parts) {
      if (part is Map<String, Object?> && part['text'] is String) {
        return part['text']! as String;
      }
    }
    return null;
  }
}

/// Offline deterministic synthesizer that builds grounded recommendations with
/// verbatim quotes and exact `(takeId, startMs, offsetMs)` citations.
class DeterministicGroundedSynthesizer implements RagSynthesizer {
  const DeterministicGroundedSynthesizer();

  @override
  String get backendName => 'deterministic_grounded';

  @override
  Future<SynthesisResult> synthesize({
    required ClassifiedQuery classified,
    required List<RetrievedChunk> retrieved,
  }) async {
    if (retrieved.isEmpty) {
      return const SynthesisResult(
        recommendation: 'No studio chunks matched the query and metadata filters.',
        citations: [],
      );
    }

    final top = retrieved.first.chunk;
    final citations = retrieved
        .map(
          (item) => Citation(
            takeId: item.chunk.takeId,
            startMs: item.chunk.startMs,
            offsetMs: item.chunk.offsetMs,
            verbatimQuote: item.chunk.transcript,
          ),
        )
        .toList();

    final summary =
        'Top match (${classified.intent.wireValue}): ${top.takeId} in ${top.sessionId} '
        '[${top.section}, startMs=${top.startMs}, offsetMs=${top.offsetMs.toStringAsFixed(1)}, '
        'confidence=${top.confidence.toStringAsFixed(2)}] "${top.transcript}". '
        'Cue: ${top.vocalCue}.';

    return SynthesisResult(recommendation: summary, citations: citations);
  }
}

/// Verifies every citation against retrieved chunks so fabricated take IDs or
/// timecodes never pass undetected.
class CitationVerifier {
  const CitationVerifier();

  CitationAuditResult audit({
    required List<Citation> citations,
    required List<RetrievedChunk> retrieved,
  }) {
    final valid = <Citation>[];
    final invalid = <Citation>[];

    for (final citation in citations) {
      final matchesRetrieved = retrieved.any((item) {
        final chunk = item.chunk;
        if (chunk.takeId != citation.takeId) return false;
        if (chunk.startMs != citation.startMs) return false;
        if ((chunk.offsetMs - citation.offsetMs).abs() > 0.05) return false;
        final quoteLower = citation.verbatimQuote.toLowerCase();
        return chunk.transcript.toLowerCase().contains(quoteLower) || chunk.vocalCue.toLowerCase().contains(quoteLower);
      });
      if (matchesRetrieved) {
        valid.add(citation);
      } else {
        invalid.add(citation);
      }
    }

    return CitationAuditResult(
      validCitations: valid,
      invalidCitations: invalid,
      passed: invalid.isEmpty,
    );
  }
}

class CitationAuditResult {
  const CitationAuditResult({
    required this.validCitations,
    required this.invalidCitations,
    required this.passed,
  });

  final List<Citation> validCitations;
  final List<Citation> invalidCitations;
  final bool passed;
}

/// Orchestrates Indexing and the 3-Step Grounded Prompt Chain:
/// 1. Classify intent + filters ([QueryClassifier])
/// 2. Filtered cosine retrieval ([HybridRetriever])
/// 3. Grounded synthesis + verbatim citation audit ([RagSynthesizer] + [CitationVerifier])
class AudioRagPipeline {
  const AudioRagPipeline({
    required this.embeddings,
    required this.vectorStore,
    required this.synthesizer,
    this.classifier = const QueryClassifier(),
    this.citationVerifier = const CitationVerifier(),
  });

  final EmbeddingClient embeddings;
  final VectorStore vectorStore;
  final RagSynthesizer synthesizer;
  final QueryClassifier classifier;
  final CitationVerifier citationVerifier;

  Future<int> indexChunks(List<StudioChunk> chunks) async {
    final indexed = <IndexedStudioChunk>[];
    for (final chunk in chunks) {
      final vector = await embeddings.embed(chunk.toEmbeddingText());
      indexed.add(IndexedStudioChunk(chunk: chunk, embedding: vector));
    }
    return vectorStore.upsertAll(indexed);
  }

  Future<RagAnswer> query(QueryRequest request) async {
    final classified = classifier.classify(request);
    final retriever = HybridRetriever(embeddings: embeddings, vectorStore: vectorStore);
    final retrieved = await retriever.retrieve(classified, topK: request.topK);
    final synthesis = await synthesizer.synthesize(classified: classified, retrieved: retrieved);
    final audit = citationVerifier.audit(citations: synthesis.citations, retrieved: retrieved);

    return RagAnswer(
      query: request.query,
      classified: classified,
      retrieved: retrieved,
      recommendation: synthesis.recommendation,
      citations: audit.validCitations,
      invalidCitations: audit.invalidCitations,
      citationAuditPassed: audit.passed,
      backend: synthesizer.backendName,
    );
  }
}
