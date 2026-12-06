import 'dart:convert';
import 'dart:math' as math;

import 'package:http/http.dart' as http;

/// Fetches a Google Cloud OAuth 2.0 bearer token for Vertex AI / Firestore.
typedef RagTokenProvider = Future<String> Function();

/// Generates L2-normalized dense embeddings for studio chunks and queries.
abstract interface class EmbeddingClient {
  int get dimensions;

  Future<List<double>> embed(String text, {String taskType = 'RETRIEVAL_DOCUMENT'});
}

/// Regional Google Cloud Vertex AI embeddings client (`text-embedding-004` by default).
class VertexAiEmbeddingClient implements EmbeddingClient {
  VertexAiEmbeddingClient({
    required this.projectId,
    required this.region,
    this.modelId = defaultModelId,
    this.dimensions = defaultDimensions,
    http.Client? httpClient,
    RagTokenProvider? tokenProvider,
  }) : _httpClient = httpClient ?? http.Client(),
       _tokenProvider = tokenProvider;

  static const String defaultModelId = 'text-embedding-004';
  static const int defaultDimensions = 768;

  static final Uri _metadataTokenUri = Uri.parse(
    'http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default/token',
  );

  final String projectId;
  final String region;
  final String modelId;
  @override
  final int dimensions;
  final http.Client _httpClient;
  final RagTokenProvider? _tokenProvider;

  Uri get endpointUri => Uri.parse(
    'https://$region-aiplatform.googleapis.com/v1/projects/$projectId/locations/$region/'
    'publishers/google/models/$modelId:predict',
  );

  @override
  Future<List<double>> embed(String text, {String taskType = 'RETRIEVAL_DOCUMENT'}) async {
    if (projectId.isEmpty) {
      throw StateError('GCP_PROJECT_ID must be configured for Vertex AI embeddings');
    }
    final token = await (_tokenProvider?.call() ?? metadataServerToken(_httpClient));
    final payload = {
      'instances': [
        {
          'content': text,
          'task_type': taskType,
        },
      ],
      'parameters': {
        'outputDimensionality': dimensions,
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
      throw StateError('Vertex AI embedding failed with HTTP ${response.statusCode}');
    }
    final decoded = jsonDecode(response.body) as Map<String, Object?>;
    final predictions = decoded['predictions'];
    if (predictions is! List || predictions.isEmpty) {
      throw const FormatException('Vertex AI returned empty embedding predictions');
    }
    final first = predictions.first;
    if (first is! Map<String, Object?>) {
      throw const FormatException('Unexpected embedding prediction format');
    }
    final embeddings = first['embeddings'];
    if (embeddings is! Map<String, Object?>) {
      throw const FormatException('Missing embeddings map in prediction');
    }
    final values = embeddings['values'];
    if (values is! List) {
      throw const FormatException('Missing embedding values list');
    }
    return values.map((entry) => (entry! as num).toDouble()).toList();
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
}

/// Pure-Dart L2-normalized token and character-trigram hash embedder.
///
/// Used for offline development, CI tests, and deterministic retrieval evals
/// without calling paid APIs.
class DeterministicHashEmbeddingClient implements EmbeddingClient {
  const DeterministicHashEmbeddingClient({this.dimensions = defaultDimensions});

  static const int defaultDimensions = 256;

  @override
  final int dimensions;

  static const Set<String> _stopWords = {
    'the',
    'a',
    'an',
    'is',
    'are',
    'in',
    'on',
    'at',
    'to',
    'for',
    'of',
    'and',
    'or',
    'with',
    'which',
    'what',
    'where',
    'show',
    'me',
    'find',
  };

  @override
  Future<List<double>> embed(String text, {String taskType = 'RETRIEVAL_DOCUMENT'}) async {
    final vector = List<double>.filled(dimensions, 0);
    final tokens = _tokenize(text);

    for (final token in tokens) {
      _accumulateFeature(vector, 'w:$token', weight: 1.5);
      if (token.length >= 3) {
        for (var index = 0; index <= token.length - 3; index++) {
          _accumulateFeature(vector, 'g:${token.substring(index, index + 3)}', weight: 0.45);
        }
      }
    }

    for (var index = 0; index < tokens.length - 1; index++) {
      _accumulateFeature(vector, 'b:${tokens[index]}_${tokens[index + 1]}', weight: 0.9);
    }

    return normalizeL2(vector);
  }

  void _accumulateFeature(List<double> vector, String feature, {required double weight}) {
    final hash = _fnv1a(feature);
    final bucket = hash % dimensions;
    final sign = ((hash >> 31) & 1) == 0 ? 1.0 : -1.0;
    vector[bucket] += sign * weight;
  }

  static int _fnv1a(String input) {
    var hash = 0x811c9dc5;
    for (final unit in utf8.encode(input)) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xffffffff;
    }
    return hash;
  }

  static List<String> _tokenize(String text) {
    return text
        .toLowerCase()
        .replaceAll(RegExp('[^a-z0-9_-]+'), ' ')
        .split(' ')
        .where((token) => token.isNotEmpty && !_stopWords.contains(token))
        .toList();
  }

  static List<double> normalizeL2(List<double> raw) {
    var sumSquares = 0.0;
    for (final value in raw) {
      sumSquares += value * value;
    }
    if (sumSquares <= 0) return raw;
    final norm = math.sqrt(sumSquares);
    return raw.map((value) => value / norm).toList();
  }

  static double cosineSimilarity(List<double> left, List<double> right) {
    final length = math.min(left.length, right.length);
    var dot = 0.0;
    var leftNormSq = 0.0;
    var rightNormSq = 0.0;
    for (var index = 0; index < length; index++) {
      dot += left[index] * right[index];
      leftNormSq += left[index] * left[index];
      rightNormSq += right[index] * right[index];
    }
    if (leftNormSq <= 0 || rightNormSq <= 0) return 0;
    return dot / (math.sqrt(leftNormSq) * math.sqrt(rightNormSq));
  }
}
