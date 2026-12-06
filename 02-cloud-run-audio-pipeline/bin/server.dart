import 'dart:io';

import 'package:shelf/shelf_io.dart' as io;
import 'package:soundstage_cloud_run_pipeline/soundstage_cloud_run_pipeline.dart';

Future<void> main() async {
  final config = PipelineConfig.fromEnvironment(Platform.environment);
  final geminiClient = switch (config.aiBackend) {
    AiBackend.vertexAi => VertexAiGeminiClient(
      projectId: config.projectId,
      region: config.region,
      modelId: config.modelId,
      tokenProvider: config.vertexAccessToken.isEmpty ? null : () async => config.vertexAccessToken,
    ),
    AiBackend.mock => const MockGeminiAudioClient(),
  };

  final pipelineService = AudioPipelineService(config: config, geminiClient: geminiClient);
  final iamSigner = (config.gcsBucket.isNotEmpty && config.signerServiceAccountEmail.isNotEmpty)
      ? IamCredentialsBlobSigner(
          serviceAccountEmail: config.signerServiceAccountEmail,
          tokenProvider: config.vertexAccessToken.isEmpty ? null : () async => config.vertexAccessToken,
        )
      : null;
  final signedUploadService = SignedUploadService(
    bucket: config.gcsBucket,
    serviceAccountEmail: config.signerServiceAccountEmail,
    blobSigner: iamSigner?.sign,
  );

  final handler = buildPipelineHandler(
    config: config,
    pipelineService: pipelineService,
    signedUploadService: signedUploadService,
    logSink: stdout.writeln,
  );

  final server = await io.serve(handler, InternetAddress.anyIPv4, config.port);
  stdout.writeln(
    'soundstage-cloud-run-pipeline listening on :${server.port} '
    '(region=${config.region}, backend=${config.aiBackend.wireValue}, model=${config.modelId})',
  );

  Future<void> shutdown(ProcessSignal _) async {
    await server.close();
    exit(0);
  }

  ProcessSignal.sigterm.watch().listen(shutdown);
  ProcessSignal.sigint.watch().listen(shutdown);
}
