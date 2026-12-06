import 'package:soundstage_audio_rag/src/models.dart';
import 'package:soundstage_audio_rag/src/prompt_chain.dart';

/// One retrieval + citation evaluation test case.
class RagEvalCase {
  const RagEvalCase({
    required this.id,
    required this.request,
    required this.expectedChunkId,
    required this.expectedIntent,
    this.expectedSectionFilter,
  });

  final String id;
  final QueryRequest request;
  final String expectedChunkId;
  final QueryIntent expectedIntent;
  final String? expectedSectionFilter;
}

/// Aggregated evaluation metrics across all golden studio RAG queries.
class RagEvalSummary {
  const RagEvalSummary({
    required this.totalCases,
    required this.recallAt1,
    required this.recallAt3,
    required this.mrr,
    required this.filterAccuracy,
    required this.hallucinatedCitationRate,
    required this.failures,
  });

  final int totalCases;
  final double recallAt1;
  final double recallAt3;
  final double mrr;
  final double filterAccuracy;
  final double hallucinatedCitationRate;
  final List<String> failures;

  bool passesStrict({double minRecallAt3 = 0.90}) =>
      recallAt3 >= minRecallAt3 && hallucinatedCitationRate == 0.0 && filterAccuracy == 1.0;

  Map<String, Object?> toJson() => {
    'totalCases': totalCases,
    'recallAt1': _round3(recallAt1),
    'recallAt3': _round3(recallAt3),
    'mrr': _round3(mrr),
    'filterAccuracy': _round3(filterAccuracy),
    'hallucinatedCitationRate': _round3(hallucinatedCitationRate),
    'failures': failures,
  };

  static double _round3(double value) => (value * 1000).roundToDouble() / 1000;
}

/// Golden synthetic multi-take dataset (12 chunks across 3 sessions, 5 sections).
List<StudioChunk> buildGoldenStudioDataset() => const [
  StudioChunk(
    chunkId: 's1-take1-verse',
    sessionId: 'session-berlin',
    takeId: 'take-01',
    section: 'verse',
    startMs: 12400,
    endMs: 18900,
    offsetMs: 420.5,
    confidence: 0.78,
    transcript: 'Midnight streets outside the venue keep humming low',
    vocalCue: 'Breathy close-mic delivery with slight room bleed',
  ),
  StudioChunk(
    chunkId: 's1-take2-verse',
    sessionId: 'session-berlin',
    takeId: 'take-02',
    section: 'verse',
    startMs: 12360,
    endMs: 18840,
    offsetMs: -115,
    confidence: 0.94,
    transcript: 'Midnight streets outside the venue keep humming low',
    vocalCue: 'Crisp doubled vocal take locked tight to acoustic pocket',
  ),
  StudioChunk(
    chunkId: 's1-take3-prechorus',
    sessionId: 'session-berlin',
    takeId: 'take-03',
    section: 'prechorus',
    startMs: 28100,
    endMs: 34500,
    offsetMs: 210,
    confidence: 0.89,
    transcript: 'Hold the lantern steady before the snare drops in',
    vocalCue: 'Rising chest belt leading into chorus transition',
  ),
  StudioChunk(
    chunkId: 's1-take2-chorus',
    sessionId: 'session-berlin',
    takeId: 'take-02',
    section: 'chorus',
    startMs: 35200,
    endMs: 44100,
    offsetMs: -115,
    confidence: 0.96,
    transcript: 'Turn the synth lights up across the open hall',
    vocalCue: 'Full harmonic chorus hook with clean falsetto lift',
  ),
  StudioChunk(
    chunkId: 's1-take4-bridge',
    sessionId: 'session-berlin',
    takeId: 'take-04',
    section: 'bridge',
    startMs: 68400,
    endMs: 76200,
    offsetMs: 845.2,
    confidence: 0.64,
    transcript: 'Count four bars of silence while the tape reels spin',
    vocalCue: 'Heavy pre-roll room bleed and late breath attack',
  ),
  StudioChunk(
    chunkId: 's2-take1-verse',
    sessionId: 'session-istanbul',
    takeId: 'take-01',
    section: 'verse',
    startMs: 9200,
    endMs: 16400,
    offsetMs: 310,
    confidence: 0.91,
    transcript: 'Ferry horns echo across the Bosphorus winter rain',
    vocalCue: 'Warm midrange baritone lead with zero clipping',
  ),
  StudioChunk(
    chunkId: 's2-take2-chorus',
    sessionId: 'session-istanbul',
    takeId: 'take-02',
    section: 'chorus',
    startMs: 31800,
    endMs: 40600,
    offsetMs: -240.5,
    confidence: 0.95,
    transcript: 'Silver waves reflect the neon stage skyline tonight',
    vocalCue: 'High-energy stadium chorus punchy consonant onsets',
  ),
  StudioChunk(
    chunkId: 's2-take3-bridge',
    sessionId: 'session-istanbul',
    takeId: 'take-03',
    section: 'bridge',
    startMs: 64100,
    endMs: 72500,
    offsetMs: 55,
    confidence: 0.87,
    transcript: 'Strip away the reverb let the acoustic strings breathe',
    vocalCue: 'Intimate whisper bridge with delicate vibrato',
  ),
  StudioChunk(
    chunkId: 's2-take4-outro',
    sessionId: 'session-istanbul',
    takeId: 'take-04',
    section: 'outro',
    startMs: 112000,
    endMs: 121400,
    offsetMs: 12.5,
    confidence: 0.92,
    transcript: 'Fade the oscillator down until only heartbeat remains',
    vocalCue: 'Sustained gentle outro resolve with clean tail',
  ),
  StudioChunk(
    chunkId: 's3-take1-prechorus',
    sessionId: 'session-stockholm',
    takeId: 'take-01',
    section: 'prechorus',
    startMs: 24500,
    endMs: 31000,
    offsetMs: 530,
    confidence: 0.82,
    transcript: 'Snow settles softly on the studio window frame',
    vocalCue: 'Legato prechorus build with subtle tape saturation',
  ),
  StudioChunk(
    chunkId: 's3-take2-chorus',
    sessionId: 'session-stockholm',
    takeId: 'take-02',
    section: 'chorus',
    startMs: 33100,
    endMs: 41900,
    offsetMs: -88,
    confidence: 0.97,
    transcript: 'Northern lights flicker above the frozen harbor pier',
    vocalCue: 'Brightest high-confidence chorus harmony take',
  ),
  StudioChunk(
    chunkId: 's3-take3-outro',
    sessionId: 'session-stockholm',
    takeId: 'take-03',
    section: 'outro',
    startMs: 108400,
    endMs: 117000,
    offsetMs: 145,
    confidence: 0.88,
    transcript: 'Close the microphone stand and let the chord ring out',
    vocalCue: 'Natural hall decay outro with spoken sigh',
  ),
];

/// Twelve golden evaluation cases covering intent routing, metadata filtering,
/// lyric search, and timing audit retrieval.
List<RagEvalCase> buildGoldenEvalCases() => const [
  RagEvalCase(
    id: 'eval-01-berlin-chorus-best',
    request: QueryRequest(query: 'Which take is the cleanest chorus in session-berlin falsetto lift?'),
    expectedChunkId: 's1-take2-chorus',
    expectedIntent: QueryIntent.takeComparison,
    expectedSectionFilter: 'chorus',
  ),
  RagEvalCase(
    id: 'eval-02-istanbul-ferry-lyric',
    request: QueryRequest(query: 'Find the lyric words about ferry horns across Bosphorus winter rain'),
    expectedChunkId: 's2-take1-verse',
    expectedIntent: QueryIntent.lyricLookup,
  ),
  RagEvalCase(
    id: 'eval-03-berlin-bridge-bleed-offset',
    request: QueryRequest(query: 'Audit offsetMs alignment on the bridge with heavy pre-roll room bleed'),
    expectedChunkId: 's1-take4-bridge',
    expectedIntent: QueryIntent.timingAudit,
    expectedSectionFilter: 'bridge',
  ),
  RagEvalCase(
    id: 'eval-04-istanbul-outro-oscillator',
    request: QueryRequest(query: 'Where is the outro line fade the oscillator down until heartbeat remains?'),
    expectedChunkId: 's2-take4-outro',
    expectedIntent: QueryIntent.lyricLookup,
    expectedSectionFilter: 'outro',
  ),
  RagEvalCase(
    id: 'eval-05-stockholm-chorus-harbor',
    request: QueryRequest(query: 'Find high confidence chorus take singing northern lights frozen harbor pier'),
    expectedChunkId: 's3-take2-chorus',
    expectedIntent: QueryIntent.takeComparison,
    expectedSectionFilter: 'chorus',
  ),
  RagEvalCase(
    id: 'eval-06-berlin-prechorus-lantern',
    request: QueryRequest(query: 'Look up the pre-chorus line hold the lantern steady before snare drops'),
    expectedChunkId: 's1-take3-prechorus',
    expectedIntent: QueryIntent.lyricLookup,
    expectedSectionFilter: 'prechorus',
  ),
  RagEvalCase(
    id: 'eval-07-istanbul-whisper-bridge',
    request: QueryRequest(query: 'Review the bridge section with whisper delicate vibrato strip away reverb'),
    expectedChunkId: 's2-take3-bridge',
    expectedIntent: QueryIntent.sectionReview,
    expectedSectionFilter: 'bridge',
  ),
  RagEvalCase(
    id: 'eval-08-stockholm-prechorus-snow',
    request: QueryRequest(query: 'Find snow settles softly on the studio window frame'),
    expectedChunkId: 's3-take1-prechorus',
    expectedIntent: QueryIntent.sectionReview,
  ),
  RagEvalCase(
    id: 'eval-09-berlin-doubled-verse',
    request: QueryRequest(
      query: 'Compare the cleanest doubled vocal verse take in session-berlin',
      minConfidence: 0.90,
    ),
    expectedChunkId: 's1-take2-verse',
    expectedIntent: QueryIntent.takeComparison,
    expectedSectionFilter: 'verse',
  ),
  RagEvalCase(
    id: 'eval-10-istanbul-chorus-neon',
    request: QueryRequest(query: 'Which chorus take has silver waves neon stage skyline punchy consonant onsets?'),
    expectedChunkId: 's2-take2-chorus',
    expectedIntent: QueryIntent.sectionReview,
    expectedSectionFilter: 'chorus',
  ),
  RagEvalCase(
    id: 'eval-11-stockholm-outro-chord',
    request: QueryRequest(query: 'Find outro words close the microphone stand and let the chord ring out'),
    expectedChunkId: 's3-take3-outro',
    expectedIntent: QueryIntent.lyricLookup,
    expectedSectionFilter: 'outro',
  ),
  RagEvalCase(
    id: 'eval-12-berlin-take1-offset',
    request: QueryRequest(
      query: 'Check sync offsetMs for session-berlin breathy close-mic delivery',
      sessionId: 'session-berlin',
      section: 'verse',
    ),
    expectedChunkId: 's1-take1-verse',
    expectedIntent: QueryIntent.timingAudit,
    expectedSectionFilter: 'verse',
  ),
];

/// Runs the golden retrieval and grounded citation audit against [pipeline].
Future<RagEvalSummary> runRagEvaluation(AudioRagPipeline pipeline) async {
  await pipeline.indexChunks(buildGoldenStudioDataset());
  final cases = buildGoldenEvalCases();

  var top1Hits = 0;
  var top3Hits = 0;
  var reciprocalRankSum = 0.0;
  var filterMatches = 0;
  var totalCitations = 0;
  var invalidCitations = 0;
  final failures = <String>[];

  for (final evalCase in cases) {
    final answer = await pipeline.query(evalCase.request);
    final ids = answer.retrieved.map((item) => item.chunk.chunkId).toList();
    final rank = ids.indexOf(evalCase.expectedChunkId);

    if (rank == 0) top1Hits++;
    if (rank >= 0 && rank < 3) {
      top3Hits++;
      reciprocalRankSum += 1.0 / (rank + 1);
    } else {
      failures.add('${evalCase.id}: expected ${evalCase.expectedChunkId}, got $ids');
    }

    final intentOk = answer.classified.intent == evalCase.expectedIntent;
    final sectionOk = answer.classified.sectionFilter == evalCase.expectedSectionFilter;
    if (intentOk && sectionOk) {
      filterMatches++;
    } else {
      failures.add(
        '${evalCase.id}: classifier mismatch intent=${answer.classified.intent.wireValue} '
        'section=${answer.classified.sectionFilter}',
      );
    }

    totalCitations += answer.citations.length + answer.invalidCitations.length;
    invalidCitations += answer.invalidCitations.length;
    if (!answer.citationAuditPassed) {
      failures.add('${evalCase.id}: hallucinated citations ${answer.invalidCitations.length}');
    }
  }

  final total = cases.length;
  return RagEvalSummary(
    totalCases: total,
    recallAt1: top1Hits / total,
    recallAt3: top3Hits / total,
    mrr: reciprocalRankSum / total,
    filterAccuracy: filterMatches / total,
    hallucinatedCitationRate: totalCitations == 0 ? 0.0 : invalidCitations / totalCitations,
    failures: failures,
  );
}
