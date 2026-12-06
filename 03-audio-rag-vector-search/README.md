# Stage 3: Grounded Audio & Lyric RAG on Google Cloud

Companion code for Article 3: indexing multi-take vocal sessions with **Gemini Embeddings (`text-embedding-004`)**, querying **Firestore Vector Search (`COSINE`)** with metadata pre-filters, and running a **3-step prompt chain** with verbatim timecode verification.

## Architecture (3-Step Prompt Chain)

1. **Step 1 (`QueryClassifier`):** Extracts structured `QueryIntent` (`take_comparison`, `lyric_lookup`, `timing_audit`, `section_review`) plus metadata filters (`sessionId`, `section`, `minConfidence`).
2. **Step 2 (`HybridRetriever`):** Embeds the query (`RETRIEVAL_QUERY`) and executes cosine similarity search with metadata filters against `InMemoryVectorStore` (offline) or `FirestoreVectorStore` (`runQuery` `findNearest` with `COSINE`).
3. **Step 3 (`RagSynthesizer` + `CitationVerifier`):** Synthesizes a studio recommendation (`VertexAiRagSynthesizer` or `DeterministicGroundedSynthesizer`) and audits every cited `(takeId, startMs, offsetMs, verbatimQuote)` against the retrieved chunks, catching any fabricated timecode in `invalidCitations`.

## Firestore Vector Index Setup (`<YOUR_PROJECT_ID>`)

Create the composite vector index on collection `soundstage_chunks` before calling `FirestoreVectorStore.search` with filters:

```bash
gcloud firestore indexes composite create \
  --project=<YOUR_PROJECT_ID> \
  --collection-group=soundstage_chunks \
  --query-scope=COLLECTION \
  --field-config=field-path=sessionId,order=ASCENDING \
  --field-config=field-path=section,order=ASCENDING \
  --field-config='field-path=embedding,vector-config={"dimension":768,"flat":{}}'
```

## Local Tests, Evals & AOT Build

`bin/server.dart` reads `GEMINI_MODEL` (defaulting to `gemini-3.5-flash` for `europe-west3` EU residency). Live evaluation against `europe-west3` Vertex AI (`text-embedding-004` 768-d + `gemini-3.5-flash`, 12 golden cases) measured `100.0%` Recall@1/Recall@3, `1.000` MRR, `0.0%` hallucinated citations, `153.07 ms` embedding p50 vs. `3,966.99 ms` synthesis p50.

```bash
# From repo root
fvm flutter pub get
make lint
make eval-rag
make aot-build
```
