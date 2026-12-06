/// High-level studio question intent extracted in Prompt Chain Step 1.
enum QueryIntent {
  takeComparison('take_comparison'),
  lyricLookup('lyric_lookup'),
  timingAudit('timing_audit'),
  sectionReview('section_review');

  const QueryIntent(this.wireValue);

  final String wireValue;

  static QueryIntent fromWire(String? raw) {
    if (raw == null) return QueryIntent.takeComparison;
    for (final intent in QueryIntent.values) {
      if (intent.wireValue == raw || intent.name == raw) return intent;
    }
    return QueryIntent.takeComparison;
  }
}

/// One indexed vocal/take segment stored with metadata and embedding vector.
class StudioChunk {
  const StudioChunk({
    required this.chunkId,
    required this.sessionId,
    required this.takeId,
    required this.section,
    required this.startMs,
    required this.endMs,
    required this.offsetMs,
    required this.confidence,
    required this.transcript,
    required this.vocalCue,
  });

  factory StudioChunk.fromJson(Map<String, Object?> json) {
    final chunkId = (json['chunkId'] as String? ?? '').trim();
    final sessionId = (json['sessionId'] as String? ?? '').trim();
    final takeId = (json['takeId'] as String? ?? '').trim();
    final section = (json['section'] as String? ?? 'other').trim().toLowerCase();
    final startMs = json['startMs'];
    final endMs = json['endMs'];
    final offsetMs = json['offsetMs'];
    final confidence = json['confidence'];
    final transcript = (json['transcript'] as String? ?? '').trim();
    final vocalCue = (json['vocalCue'] as String? ?? '').trim();

    if (chunkId.isEmpty || sessionId.isEmpty || takeId.isEmpty || transcript.isEmpty) {
      throw const BadRequestException('chunkId, sessionId, takeId, and transcript are required');
    }
    if (startMs is! int || endMs is! int || endMs < startMs) {
      throw const BadRequestException('startMs and endMs must be integers with endMs >= startMs');
    }
    if (offsetMs is! num || confidence is! num) {
      throw const BadRequestException('offsetMs and confidence must be numeric');
    }

    return StudioChunk(
      chunkId: chunkId,
      sessionId: sessionId,
      takeId: takeId,
      section: section,
      startMs: startMs,
      endMs: endMs,
      offsetMs: offsetMs.toDouble(),
      confidence: confidence.toDouble().clamp(0, 1),
      transcript: transcript,
      vocalCue: vocalCue,
    );
  }

  final String chunkId;
  final String sessionId;
  final String takeId;
  final String section;
  final int startMs;
  final int endMs;
  final double offsetMs;
  final double confidence;
  final String transcript;
  final String vocalCue;

  /// Canonical text embedded for retrieval.
  String toEmbeddingText() {
    final cuePart = vocalCue.isEmpty ? '' : ' Vocal cue: $vocalCue.';
    return 'Session $sessionId, $takeId, section $section (${startMs}ms-${endMs}ms, '
        'offset ${offsetMs.toStringAsFixed(1)}ms, confidence ${confidence.toStringAsFixed(2)}): '
        '$transcript.$cuePart';
  }

  Map<String, Object?> toJson() => {
    'chunkId': chunkId,
    'sessionId': sessionId,
    'takeId': takeId,
    'section': section,
    'startMs': startMs,
    'endMs': endMs,
    'offsetMs': offsetMs,
    'confidence': confidence,
    'transcript': transcript,
    'vocalCue': vocalCue,
  };
}

/// Output of Prompt Chain Step 1 (`QueryClassifier`).
class ClassifiedQuery {
  const ClassifiedQuery({
    required this.intent,
    required this.normalizedQuery,
    this.sessionIdFilter,
    this.sectionFilter,
    this.minConfidence,
  });

  final QueryIntent intent;
  final String normalizedQuery;
  final String? sessionIdFilter;
  final String? sectionFilter;
  final double? minConfidence;

  Map<String, Object?> toJson() => {
    'intent': intent.wireValue,
    'normalizedQuery': normalizedQuery,
    'sessionIdFilter': ?sessionIdFilter,
    'sectionFilter': ?sectionFilter,
    'minConfidence': ?minConfidence,
  };
}

/// One vector-search match returned in Prompt Chain Step 2.
class RetrievedChunk {
  const RetrievedChunk({required this.chunk, required this.score});

  final StudioChunk chunk;
  final double score;

  Map<String, Object?> toJson() => {
    'chunk': chunk.toJson(),
    'score': score,
  };
}

/// Verbatim evidence pointer attached to a grounded recommendation.
class Citation {
  const Citation({
    required this.takeId,
    required this.startMs,
    required this.offsetMs,
    required this.verbatimQuote,
  });

  factory Citation.fromJson(Map<String, Object?> json) {
    final takeId = (json['takeId'] as String? ?? '').trim();
    final startMs = json['startMs'];
    final offsetMs = json['offsetMs'];
    final quote = (json['verbatimQuote'] as String? ?? '').trim();
    if (takeId.isEmpty || startMs is! int || offsetMs is! num || quote.isEmpty) {
      throw const FormatException('Invalid citation object');
    }
    return Citation(
      takeId: takeId,
      startMs: startMs,
      offsetMs: offsetMs.toDouble(),
      verbatimQuote: quote,
    );
  }

  final String takeId;
  final int startMs;
  final double offsetMs;
  final String verbatimQuote;

  Map<String, Object?> toJson() => {
    'takeId': takeId,
    'startMs': startMs,
    'offsetMs': offsetMs,
    'verbatimQuote': verbatimQuote,
  };
}

/// Final response from the 3-step grounded RAG chain.
class RagAnswer {
  const RagAnswer({
    required this.query,
    required this.classified,
    required this.retrieved,
    required this.recommendation,
    required this.citations,
    required this.invalidCitations,
    required this.citationAuditPassed,
    required this.backend,
  });

  final String query;
  final ClassifiedQuery classified;
  final List<RetrievedChunk> retrieved;
  final String recommendation;
  final List<Citation> citations;
  final List<Citation> invalidCitations;
  final bool citationAuditPassed;
  final String backend;

  Map<String, Object?> toJson() => {
    'query': query,
    'classified': classified.toJson(),
    'retrieved': retrieved.map((item) => item.toJson()).toList(),
    'recommendation': recommendation,
    'citations': citations.map((item) => item.toJson()).toList(),
    'invalidCitations': invalidCitations.map((item) => item.toJson()).toList(),
    'citationAuditPassed': citationAuditPassed,
    'backend': backend,
  };
}

/// Request body for `POST /v1/sessions/index`.
class IndexRequest {
  const IndexRequest({required this.chunks});

  factory IndexRequest.fromJson(Map<String, Object?> json) {
    final rawChunks = json['chunks'];
    if (rawChunks is! List<Object?> || rawChunks.isEmpty) {
      throw const BadRequestException('chunks must be a non-empty array');
    }
    final parsed = <StudioChunk>[];
    for (final item in rawChunks) {
      if (item is! Map<String, Object?>) {
        throw const BadRequestException('Each chunk must be a JSON object');
      }
      parsed.add(StudioChunk.fromJson(item));
    }
    return IndexRequest(chunks: parsed);
  }

  final List<StudioChunk> chunks;
}

/// Request body for `POST /v1/rag/query`.
class QueryRequest {
  const QueryRequest({
    required this.query,
    this.sessionId,
    this.section,
    this.minConfidence,
    this.topK = 3,
  });

  factory QueryRequest.fromJson(Map<String, Object?> json) {
    final query = (json['query'] as String? ?? '').trim();
    if (query.isEmpty) {
      throw const BadRequestException('query must not be empty');
    }
    final sessionId = (json['sessionId'] as String?)?.trim();
    final section = (json['section'] as String?)?.trim().toLowerCase();
    final minConfidence = json['minConfidence'];
    final topK = json['topK'];
    if (minConfidence != null && minConfidence is! num) {
      throw const BadRequestException('minConfidence must be a number');
    }
    if (topK != null && (topK is! int || topK <= 0 || topK > 20)) {
      throw const BadRequestException('topK must be an integer between 1 and 20');
    }
    return QueryRequest(
      query: query,
      sessionId: (sessionId == null || sessionId.isEmpty) ? null : sessionId,
      section: (section == null || section.isEmpty) ? null : section,
      minConfidence: minConfidence is num ? minConfidence.toDouble() : null,
      topK: topK is int ? topK : 3,
    );
  }

  final String query;
  final String? sessionId;
  final String? section;
  final double? minConfidence;
  final int topK;
}

/// Mapped to HTTP 400.
class BadRequestException implements Exception {
  const BadRequestException(this.message);

  final String message;

  @override
  String toString() => message;
}
