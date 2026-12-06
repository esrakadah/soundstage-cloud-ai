import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:soundstage_cloud_run_pipeline/soundstage_cloud_run_pipeline.dart';
import 'package:test/test.dart';

void main() {
  group('VertexAiGeminiClient', () {
    test('builds europe-west3 endpoint, inlineData request, and strips markdown fences', () async {
      late http.Request capturedRequest;
      final mockHttp = MockClient((request) async {
        capturedRequest = request;
        return http.Response(
          jsonEncode({
            'candidates': [
              {
                'content': {
                  'parts': [
                    {
                      'text':
                          '```json\n'
                          '{"lines": [{"text": "She will be loved", "section": "chorus", "confidence": 1.4}, '
                          '{"text": "", "section": "verse"}, '
                          '{"text": "Tap snaps here", "section": "unknownSection", "confidence": -0.2}]}\n'
                          '```',
                    },
                  ],
                },
              },
            ],
          }),
          200,
        );
      });

      final client = VertexAiGeminiClient(
        projectId: 'my-cloud-project',
        region: 'europe-west3',
        modelId: 'gemini-3.8-flash',
        httpClient: mockHttp,
        tokenProvider: () async => 'test-oauth-token',
      );

      final result = await client.transcribeInline(Uint8List.fromList([1, 2, 3, 4]));

      expect(
        capturedRequest.url.toString(),
        'https://europe-west3-aiplatform.googleapis.com/v1/projects/my-cloud-project/'
        'locations/europe-west3/publishers/google/models/gemini-3.8-flash:generateContent',
      );
      expect(capturedRequest.headers['Authorization'], 'Bearer test-oauth-token');

      final body = jsonDecode(capturedRequest.body) as Map<String, Object?>;
      final contents = body['contents']! as List<Object?>;
      final parts = (contents.first! as Map<String, Object?>)['parts']! as List<Object?>;
      final audioPart = parts[1]! as Map<String, Object?>;
      expect(audioPart['inlineData'], {
        'mimeType': 'audio/wav',
        'data': base64Encode([1, 2, 3, 4]),
      });

      expect(result.source, TranscriptionSource.model);
      expect(result.lines.length, 2);
      expect(result.lines[0].text, 'She will be loved');
      expect(result.lines[0].section, LyricSection.chorus);
      expect(result.lines[0].confidence, 1.0);
      expect(result.lines[1].text, 'Tap snaps here');
      expect(result.lines[1].section, LyricSection.other);
      expect(result.lines[1].confidence, 0.0);
    });

    test('uses fileData with fileUri for GCS stems', () async {
      late Map<String, Object?> capturedBody;
      final mockHttp = MockClient((request) async {
        capturedBody = jsonDecode(request.body) as Map<String, Object?>;
        return http.Response(
          jsonEncode({
            'candidates': [
              {
                'content': {
                  'parts': [
                    {'text': '{"lines":[{"text":"Long stem line","section":"verse","confidence":0.91}]}'},
                  ],
                },
              },
            ],
          }),
          200,
        );
      });

      final client = VertexAiGeminiClient(
        projectId: 'my-cloud-project',
        region: 'europe-west1',
        modelId: 'gemini-3.8-flash',
        httpClient: mockHttp,
        tokenProvider: () async => 'token-2',
      );

      final result = await client.transcribeGcsUri('gs://my-bucket/stems/s1/t1.wav');
      final contents = capturedBody['contents']! as List<Object?>;
      final parts = (contents.first! as Map<String, Object?>)['parts']! as List<Object?>;
      final audioPart = parts[1]! as Map<String, Object?>;

      expect(audioPart['fileData'], {
        'mimeType': 'audio/wav',
        'fileUri': 'gs://my-bucket/stems/s1/t1.wav',
      });
      expect(result.lines.single.text, 'Long stem line');
    });

    test('throws VertexAiHttpException on non-2xx responses', () async {
      final mockHttp = MockClient((_) async => http.Response('{"error":"quota exceeded"}', 429));
      final client = VertexAiGeminiClient(
        projectId: 'my-cloud-project',
        region: 'europe-west3',
        modelId: 'gemini-3.8-flash',
        httpClient: mockHttp,
        tokenProvider: () async => 'token-3',
      );

      await expectLater(
        client.transcribeInline(Uint8List.fromList([1, 2])),
        throwsA(isA<VertexAiHttpException>().having((e) => e.statusCode, 'statusCode', 429)),
      );
    });
  });
}
