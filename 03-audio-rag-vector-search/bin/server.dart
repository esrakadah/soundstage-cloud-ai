import 'dart:io';

import 'package:shelf/shelf_io.dart' as io;
import 'package:soundstage_audio_rag/soundstage_audio_rag.dart';

Future<void> main() async {
  final env = Platform.environment;
  final port = int.tryParse(env['PORT'] ?? '') ?? 8080;
  final projectId = (env['GCP_PROJECT_ID'] ?? '').trim();
  final region = (env['GCP_REGION'] ?? 'europe-west3').trim();
  final geminiModelRaw = (env['GEMINI_MODEL'] ?? VertexAiRagSynthesizer.defaultModelId).trim();
  final geminiModel = geminiModelRaw.isEmpty ? VertexAiRagSynthesizer.defaultModelId : geminiModelRaw;
  final backend = (env['RAG_BACKEND'] ?? (projectId.isEmpty ? 'offline' : 'vertex_ai')).trim();
  final token = (env['VERTEX_ACCESS_TOKEN'] ?? '').trim();
  final tokenProvider = token.isEmpty ? null : () async => token;

  final embeddings = backend == 'vertex_ai'
      ? VertexAiEmbeddingClient(projectId: projectId, region: region, tokenProvider: tokenProvider)
      : const DeterministicHashEmbeddingClient();

  final vectorStore = backend == 'vertex_ai'
      ? FirestoreVectorStore(projectId: projectId, tokenProvider: tokenProvider)
      : InMemoryVectorStore();

  final synthesizer = backend == 'vertex_ai'
      ? VertexAiRagSynthesizer(
          projectId: projectId,
          region: region,
          modelId: geminiModel,
          tokenProvider: tokenProvider,
        )
      : const DeterministicGroundedSynthesizer();

  final pipeline = AudioRagPipeline(
    embeddings: embeddings,
    vectorStore: vectorStore,
    synthesizer: synthesizer,
  );

  // Pre-seed golden sample takes in offline mode so GET/POST smoke tests answer immediately.
  if (backend != 'vertex_ai') {
    await pipeline.indexChunks(buildGoldenStudioDataset());
  }

  final handler = buildRagHandler(
    pipeline: pipeline,
    region: region,
    vectorStoreName: backend == 'vertex_ai' ? 'firestore_vector_search' : 'in_memory_cosine',
    logSink: stdout.writeln,
  );

  final server = await io.serve(handler, InternetAddress.anyIPv4, port);
  stdout.writeln(
    'soundstage-audio-rag listening on :${server.port} (region=$region, backend=$backend, model=$geminiModel)',
  );

  Future<void> shutdown(ProcessSignal _) async {
    await server.close();
    exit(0);
  }

  ProcessSignal.sigterm.watch().listen(shutdown);
  ProcessSignal.sigint.watch().listen(shutdown);
}
