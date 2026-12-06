import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:soundstage_cloud_run_pipeline/soundstage_cloud_run_pipeline.dart';
import 'package:test/test.dart';

void main() {
  group('SignedUploadService', () {
    DateTime fixedClock() => DateTime.utc(2026, 12, 20, 10, 15, 30);

    test('produces deterministic dry-run V4 URL when bucket is unset', () async {
      final service = SignedUploadService(bucket: '', clock: fixedClock);
      final response = await service.createUploadUrl(
        const SignedUploadRequest(
          sessionId: 'session_01',
          takeId: 'take-main',
          contentType: 'audio/wav',
          sizeBytes: 18 * 1024 * 1024,
        ),
      );

      expect(response.signedMode, 'dry_run');
      expect(response.method, 'PUT');
      expect(response.objectPath, 'stems/session_01/take-main.wav');
      expect(response.gcsUri, 'gs://soundstage-stems-preview/stems/session_01/take-main.wav');
      expect(response.requiredHeaders, {'Content-Type': 'audio/wav'});
      expect(response.expiresAtIso, '2026-12-20T10:30:30.000Z');
      expect(response.uploadUrl, contains('X-Goog-Algorithm=GOOG4-RSA-SHA256'));
      expect(response.uploadUrl, contains('X-Goog-Date=20261220T101530Z'));
      expect(response.uploadUrl, contains('X-Goog-Expires=900'));
    });

    test('uses BlobSigner for v4_iam_signed mode when bucket and signer are provided', () async {
      List<int>? capturedPayload;
      final service = SignedUploadService(
        bucket: 'soundstage-eu-stems',
        serviceAccountEmail: 'pipeline@example.iam.gserviceaccount.com',
        clock: fixedClock,
        blobSigner: (bytes) async {
          capturedPayload = bytes;
          return 'deadbeef1234';
        },
      );

      final response = await service.createUploadUrl(
        const SignedUploadRequest(
          sessionId: 'abc-123',
          takeId: 'vocal_stem',
          contentType: 'audio/wav',
          sizeBytes: 25 * 1024 * 1024,
        ),
      );

      expect(response.signedMode, 'v4_iam_signed');
      expect(response.gcsUri, 'gs://soundstage-eu-stems/stems/abc-123/vocal_stem.wav');
      expect(response.uploadUrl, endsWith('&X-Goog-Signature=deadbeef1234'));
      expect(capturedPayload, isNotNull);

      final signedText = utf8.decode(capturedPayload!);
      final lines = signedText.split('\n');
      expect(lines[0], 'GOOG4-RSA-SHA256');
      expect(lines[1], '20261220T101530Z');
      expect(lines[2], '20261220/auto/storage/goog4_request');
      expect(lines[3].length, sha256.convert(const []).toString().length);
    });

    test('rejects unsafe path segments, wrong content type, and oversized files', () async {
      final service = SignedUploadService(bucket: 'soundstage-eu-stems', clock: fixedClock);

      await expectLater(
        service.createUploadUrl(
          const SignedUploadRequest(
            sessionId: '../escape',
            takeId: 'take1',
            contentType: 'audio/wav',
            sizeBytes: 1024,
          ),
        ),
        throwsA(isA<BadRequestException>()),
      );

      await expectLater(
        service.createUploadUrl(
          const SignedUploadRequest(
            sessionId: 'session1',
            takeId: 'take1',
            contentType: 'audio/mp3',
            sizeBytes: 1024,
          ),
        ),
        throwsA(isA<BadRequestException>()),
      );

      await expectLater(
        service.createUploadUrl(
          const SignedUploadRequest(
            sessionId: 'session1',
            takeId: 'take1',
            contentType: 'audio/wav',
            sizeBytes: SignedUploadService.maxUploadBytes + 1,
          ),
        ),
        throwsA(isA<BadRequestException>()),
      );
    });

    test('IamCredentialsBlobSigner calls iamcredentials signBlob and returns lowercase hex', () async {
      late http.Request capturedRequest;
      final mockHttp = MockClient((request) async {
        capturedRequest = request;
        return http.Response(
          jsonEncode({
            'signedBlob': base64Encode([0xde, 0xad, 0xbe, 0xef, 0x09]),
          }),
          200,
        );
      });

      final signer = IamCredentialsBlobSigner(
        serviceAccountEmail: 'pipeline@example.iam.gserviceaccount.com',
        httpClient: mockHttp,
        tokenProvider: () async => 'iam-oauth-token',
      );
      final service = SignedUploadService(
        bucket: 'soundstage-eu-stems',
        serviceAccountEmail: 'pipeline@example.iam.gserviceaccount.com',
        clock: fixedClock,
        blobSigner: signer.sign,
      );

      final response = await service.createUploadUrl(
        const SignedUploadRequest(
          sessionId: 'eu-session-01',
          takeId: 'take-02',
          contentType: 'audio/wav',
          sizeBytes: 18 * 1024 * 1024,
        ),
      );

      expect(
        capturedRequest.url.toString(),
        'https://iamcredentials.googleapis.com/v1/projects/-/serviceAccounts/'
        'pipeline%40example.iam.gserviceaccount.com:signBlob',
      );
      expect(capturedRequest.headers['Authorization'], 'Bearer iam-oauth-token');
      final decodedBody = jsonDecode(capturedRequest.body) as Map<String, Object?>;
      expect(decodedBody['payload'], isA<String>());
      expect(response.signedMode, 'v4_iam_signed');
      expect(response.uploadUrl, endsWith('&X-Goog-Signature=deadbeef09'));
    });
  });
}
