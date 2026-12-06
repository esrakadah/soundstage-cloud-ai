import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:soundstage_cloud_run_pipeline/src/models.dart';

/// Fetches a Google Cloud OAuth 2.0 bearer token for Vertex AI requests.
typedef TokenProvider = Future<String> Function();

/// Transcription reply returned by a [GeminiAudioClient].
class GeminiTranscriptionResult {
  const GeminiTranscriptionResult({required this.lines, required this.source});

  final List<TranscribedLine> lines;
  final TranscriptionSource source;
}

/// Abstracts Gemini audio transcription so local runs and benchmarks can swap
/// regional EU Vertex AI for a deterministic offline implementation.
abstract interface class GeminiAudioClient {
  Future<GeminiTranscriptionResult> transcribeInline(Uint8List wavBytes);

  Future<GeminiTranscriptionResult> transcribeGcsUri(String gcsUri, {String mimeType = 'audio/wav'});
}

/// Calls regional Google Cloud Vertex AI (`europe-west3` by default) using
/// service-account OAuth tokens so no API key ships in client apps.
class VertexAiGeminiClient implements GeminiAudioClient {
  VertexAiGeminiClient({
    required this.projectId,
    required this.region,
    required this.modelId,
    http.Client? httpClient,
    TokenProvider? tokenProvider,
  }) : _httpClient = httpClient ?? http.Client(),
       _tokenProvider = tokenProvider;

  static const String instructions =
      'You transcribe sung vocals. The audio is the isolated vocal of one song. '
      "Return every sung line in order. Keep the singer's words as sung, do not correct "
      'grammar, do not add lines you cannot hear, and leave out anything that is not singing. '
      'For each line give the section you think it belongs to and your confidence in the words '
      'as a number from 0 to 1.';

  static const String prompt = 'Transcribe this vocal recording.';
  static const String wavMimeType = 'audio/wav';
  static const String jsonMimeType = 'application/json';

  static final Uri _metadataTokenUri = Uri.parse(
    'http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default/token',
  );

  final String projectId;
  final String region;
  final String modelId;
  final http.Client _httpClient;
  final TokenProvider? _tokenProvider;

  Uri get endpointUri => Uri.parse(
    'https://$region-aiplatform.googleapis.com/v1/projects/$projectId/locations/$region/'
    'publishers/google/models/$modelId:generateContent',
  );

  static Map<String, Object?> responseSchemaJson() => {
    'type': 'OBJECT',
    'required': const ['lines'],
    'properties': {
      'lines': {
        'type': 'ARRAY',
        'items': {
          'type': 'OBJECT',
          'required': const [TranscribedLine.textKey, TranscribedLine.sectionKey],
          'properties': {
            TranscribedLine.textKey: {
              'type': 'STRING',
              'description': 'The words of one sung line',
            },
            TranscribedLine.sectionKey: {
              'type': 'STRING',
              'enum': LyricSection.values.map((section) => section.name).toList(),
              'description': 'The part of the song this line belongs to',
            },
            TranscribedLine.confidenceKey: {
              'type': 'NUMBER',
              'description': 'Confidence in the words, 0 to 1',
            },
          },
        },
      },
    },
  };

  @override
  Future<GeminiTranscriptionResult> transcribeInline(Uint8List wavBytes) {
    final payload = _buildRequestPayload(
      audioPart: {
        'inlineData': {
          'mimeType': wavMimeType,
          'data': base64Encode(wavBytes),
        },
      },
    );
    return _sendGenerateContent(payload);
  }

  @override
  Future<GeminiTranscriptionResult> transcribeGcsUri(String gcsUri, {String mimeType = wavMimeType}) {
    final payload = _buildRequestPayload(
      audioPart: {
        'fileData': {
          'mimeType': mimeType,
          'fileUri': gcsUri,
        },
      },
    );
    return _sendGenerateContent(payload);
  }

  Map<String, Object?> _buildRequestPayload({required Map<String, Object?> audioPart}) => {
    'systemInstruction': {
      'parts': const [
        {'text': instructions},
      ],
    },
    'contents': [
      {
        'role': 'user',
        'parts': [
          const {'text': prompt},
          audioPart,
        ],
      },
    ],
    'generationConfig': {
      'responseMimeType': jsonMimeType,
      'responseSchema': responseSchemaJson(),
    },
  };

  Future<GeminiTranscriptionResult> _sendGenerateContent(Map<String, Object?> payload) async {
    if (projectId.isEmpty) {
      throw StateError('GCP_PROJECT_ID must be configured for Vertex AI requests');
    }
    final token = await (_tokenProvider?.call() ?? metadataServerToken(_httpClient));
    final response = await _httpClient.post(
      endpointUri,
      headers: {
        'Authorization': 'Bearer $token',
        'Content-Type': 'application/json',
      },
      body: jsonEncode(payload),
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw VertexAiHttpException(response.statusCode, response.body);
    }
    final decoded = jsonDecode(response.body) as Map<String, Object?>;
    final rawText = extractFirstCandidateText(decoded);
    if (rawText == null) {
      throw const FormatException('Vertex AI returned no candidate text');
    }
    return GeminiTranscriptionResult(lines: parseReply(rawText), source: TranscriptionSource.model);
  }

  static Future<String> metadataServerToken(http.Client client) async {
    final response = await client.get(
      _metadataTokenUri,
      headers: const {'Metadata-Flavor': 'Google'},
    );
    if (response.statusCode != 200) {
      throw StateError('Metadata token request failed with HTTP ${response.statusCode}');
    }
    final decoded = jsonDecode(response.body) as Map<String, Object?>;
    final token = decoded['access_token'] as String? ?? '';
    if (token.isEmpty) {
      throw StateError('Metadata server returned an empty access_token');
    }
    return token;
  }

  static String? extractFirstCandidateText(Map<String, Object?> responseJson) {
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

  /// Parses structured JSON lines, stripping accidental markdown fences.
  static List<TranscribedLine> parseReply(String raw) {
    final cleaned = _cleanJsonPayload(raw);
    final decoded = jsonDecode(cleaned);
    if (decoded is! Map<String, Object?>) {
      throw const FormatException('Expected a JSON object with a lines array');
    }
    final rawLines = decoded['lines'];
    if (rawLines is! List) return const [];
    final lines = <TranscribedLine>[];
    for (final item in rawLines) {
      if (item is Map<String, Object?>) {
        final parsed = TranscribedLine.fromJson(item);
        if (parsed.text.isNotEmpty) {
          lines.add(parsed);
        }
      }
    }
    return lines;
  }

  static String _cleanJsonPayload(String raw) {
    final trimmed = raw.trim();
    if (!trimmed.startsWith('```')) return trimmed;
    final lines = trimmed.split('\n');
    if (lines.length >= 2 && lines.last.trim() == '```') {
      return lines.sublist(1, lines.length - 1).join('\n').trim();
    }
    return trimmed;
  }
}

/// Offline deterministic mock client for local runs, unit tests, and DSP+HTTP
/// benchmarks without live Vertex AI charges.
class MockGeminiAudioClient implements GeminiAudioClient {
  const MockGeminiAudioClient();

  @override
  Future<GeminiTranscriptionResult> transcribeInline(Uint8List wavBytes) async {
    return const GeminiTranscriptionResult(
      lines: [
        TranscribedLine(text: 'Hold on through the quiet intro', section: LyricSection.verse, confidence: 0.94),
        TranscribedLine(text: 'Signal snaps cleanly to the beat', section: LyricSection.chorus, confidence: 0.97),
      ],
      source: TranscriptionSource.mock,
    );
  }

  @override
  Future<GeminiTranscriptionResult> transcribeGcsUri(String gcsUri, {String mimeType = 'audio/wav'}) async {
    return const GeminiTranscriptionResult(
      lines: [
        TranscribedLine(
          text: 'Streamed full stem beyond fourteen megabytes',
          section: LyricSection.verse,
          confidence: 0.92,
        ),
        TranscribedLine(text: 'Signed upload clears the client cap', section: LyricSection.chorus, confidence: 0.96),
      ],
      source: TranscriptionSource.mock,
    );
  }
}

/// Sanitized HTTP error from Vertex AI so raw headers/bodies stay in logs.
class VertexAiHttpException implements Exception {
  const VertexAiHttpException(this.statusCode, this.body);

  final int statusCode;
  final String body;

  @override
  String toString() => 'Vertex AI HTTP $statusCode';
}
