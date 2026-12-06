import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:soundstage_cloud_run_pipeline/src/models.dart';
import 'package:soundstage_cloud_run_pipeline/src/vertex_gemini_client.dart';

/// Signs a V4 SHA-256 digest using a Google Cloud service account (for example
/// via IAM Credentials `projects.serviceAccounts.signBlob`) and returns lowercase hex.
typedef BlobSigner = Future<String> Function(List<int> bytesToSign);

/// Signs V4 canonical request digests via IAM Credentials
/// `projects.serviceAccounts.signBlob` so Cloud Run instances without private key
/// JSON files can mint production GCS signed PUT URLs.
class IamCredentialsBlobSigner {
  IamCredentialsBlobSigner({
    required this.serviceAccountEmail,
    http.Client? httpClient,
    TokenProvider? tokenProvider,
  }) : _httpClient = httpClient ?? http.Client(),
       _tokenProvider = tokenProvider;

  final String serviceAccountEmail;
  final http.Client _httpClient;
  final TokenProvider? _tokenProvider;

  Uri get signBlobUri => Uri.parse(
    'https://iamcredentials.googleapis.com/v1/projects/-/serviceAccounts/'
    '${Uri.encodeComponent(serviceAccountEmail)}:signBlob',
  );

  Future<String> sign(List<int> bytesToSign) async {
    if (serviceAccountEmail.isEmpty) {
      throw StateError('SIGNER_SERVICE_ACCOUNT_EMAIL must be configured for IAM signBlob');
    }
    final token = await (_tokenProvider?.call() ?? VertexAiGeminiClient.metadataServerToken(_httpClient));
    final response = await _httpClient.post(
      signBlobUri,
      headers: {
        'Authorization': 'Bearer $token',
        'Content-Type': 'application/json',
      },
      body: jsonEncode({'payload': base64Encode(bytesToSign)}),
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError('IAM signBlob failed with HTTP ${response.statusCode}');
    }
    final decoded = jsonDecode(response.body) as Map<String, Object?>;
    final signedBlob = decoded['signedBlob'] as String? ?? '';
    if (signedBlob.isEmpty) {
      throw StateError('IAM signBlob returned an empty signedBlob');
    }
    final signatureBytes = base64Decode(signedBlob);
    return signatureBytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
  }
}

/// Generates Google Cloud Storage V4 signed PUT upload URLs so audio stems
/// larger than the 14 MB inline Gemini cap bypass client-side size limits.
class SignedUploadService {
  SignedUploadService({
    required String bucket,
    String serviceAccountEmail = '',
    DateTime Function()? clock,
    BlobSigner? blobSigner,
    this.expirationSeconds = defaultExpirationSeconds,
  }) : _bucket = bucket.trim(),
       _serviceAccountEmail = serviceAccountEmail.trim(),
       _clock = clock ?? _utcNow,
       _blobSigner = blobSigner;

  static const int defaultExpirationSeconds = 900;
  static const int maxUploadBytes = 250 * 1024 * 1024;
  static const String requiredContentType = 'audio/wav';
  static final RegExp _identifierPattern = RegExp(r'^[a-zA-Z0-9_-]{1,64}$');

  final String _bucket;
  final String _serviceAccountEmail;
  final DateTime Function() _clock;
  final BlobSigner? _blobSigner;
  final int expirationSeconds;

  static DateTime _utcNow() => DateTime.now().toUtc();

  Future<SignedUploadResponse> createUploadUrl(SignedUploadRequest request) async {
    _validateRequest(request);
    final nowUtc = _clock().toUtc();
    final expiresAt = nowUtc.add(Duration(seconds: expirationSeconds));
    final objectPath = 'stems/${request.sessionId}/${request.takeId}.wav';
    final effectiveBucket = _bucket.isEmpty ? 'soundstage-stems-preview' : _bucket;
    final gcsUri = 'gs://$effectiveBucket/$objectPath';

    final timestamp = _formatTimestamp(nowUtc);
    final datestamp = timestamp.substring(0, 8);
    final account = _serviceAccountEmail.isEmpty ? 'soundstage-pipeline@local.invalid' : _serviceAccountEmail;
    final credentialScope = '$datestamp/auto/storage/goog4_request';
    final canonicalQuery = buildCanonicalQuery(
      credential: '$account/$credentialScope',
      timestamp: timestamp,
      expirationSeconds: expirationSeconds,
    );
    final canonicalRequest = buildV4CanonicalRequest(
      method: 'PUT',
      canonicalUri: '/$effectiveBucket/$objectPath',
      canonicalQuery: canonicalQuery,
    );
    final stringToSign = buildStringToSign(
      timestamp: timestamp,
      credentialScope: credentialScope,
      canonicalRequest: canonicalRequest,
    );

    final signer = _blobSigner;
    final String signature;
    final String signedMode;
    if (signer != null && _bucket.isNotEmpty) {
      signature = await signer(utf8.encode(stringToSign));
      signedMode = 'v4_iam_signed';
    } else {
      signature = sha256.convert(utf8.encode(stringToSign)).toString();
      signedMode = 'dry_run';
    }

    final uploadUrl =
        'https://storage.googleapis.com/$effectiveBucket/$objectPath?$canonicalQuery&X-Goog-Signature=$signature';

    return SignedUploadResponse(
      uploadUrl: uploadUrl,
      gcsUri: gcsUri,
      objectPath: objectPath,
      method: 'PUT',
      requiredHeaders: const {'Content-Type': requiredContentType},
      expiresAtIso: expiresAt.toIso8601String(),
      signedMode: signedMode,
    );
  }

  void _validateRequest(SignedUploadRequest request) {
    if (!_identifierPattern.hasMatch(request.sessionId)) {
      throw const BadRequestException(r'sessionId must match ^[a-zA-Z0-9_-]{1,64}$');
    }
    if (!_identifierPattern.hasMatch(request.takeId)) {
      throw const BadRequestException(r'takeId must match ^[a-zA-Z0-9_-]{1,64}$');
    }
    if (request.contentType != requiredContentType) {
      throw const BadRequestException('contentType must be audio/wav');
    }
    if (request.sizeBytes <= 0 || request.sizeBytes > maxUploadBytes) {
      throw const BadRequestException('sizeBytes must be between 1 and 262144000 (250 MB)');
    }
  }

  static String buildCanonicalQuery({
    required String credential,
    required String timestamp,
    required int expirationSeconds,
  }) {
    final params = <String, String>{
      'X-Goog-Algorithm': 'GOOG4-RSA-SHA256',
      'X-Goog-Credential': credential,
      'X-Goog-Date': timestamp,
      'X-Goog-Expires': '$expirationSeconds',
      'X-Goog-SignedHeaders': 'content-type;host',
    };
    final keys = params.keys.toList()..sort();
    return keys.map((key) => '${Uri.encodeQueryComponent(key)}=${Uri.encodeQueryComponent(params[key]!)}').join('&');
  }

  static String buildV4CanonicalRequest({
    required String method,
    required String canonicalUri,
    required String canonicalQuery,
  }) {
    final encodedUri = canonicalUri
        .split('/')
        .map((segment) => segment.isEmpty ? '' : Uri.encodeComponent(segment))
        .join('/');
    return [
      method,
      encodedUri,
      canonicalQuery,
      'content-type:$requiredContentType',
      'host:storage.googleapis.com',
      '',
      'content-type;host',
      'UNSIGNED-PAYLOAD',
    ].join('\n');
  }

  static String buildStringToSign({
    required String timestamp,
    required String credentialScope,
    required String canonicalRequest,
  }) {
    final requestHash = sha256.convert(utf8.encode(canonicalRequest)).toString();
    return [
      'GOOG4-RSA-SHA256',
      timestamp,
      credentialScope,
      requestHash,
    ].join('\n');
  }

  static String _formatTimestamp(DateTime utc) {
    final year = utc.year.toString().padLeft(4, '0');
    final month = utc.month.toString().padLeft(2, '0');
    final day = utc.day.toString().padLeft(2, '0');
    final hour = utc.hour.toString().padLeft(2, '0');
    final minute = utc.minute.toString().padLeft(2, '0');
    final second = utc.second.toString().padLeft(2, '0');
    return '$year$month${day}T$hour$minute${second}Z';
  }
}
