# Build a standalone native Dart AOT binary for the Stage 3 Audio & Lyric RAG service.
FROM dart:3.12 AS build
WORKDIR /app

COPY 01-dsp-web-audio/dsp_alignment/pubspec.yaml 01-dsp-web-audio/dsp_alignment/pubspec.yaml
COPY 03-audio-rag-vector-search/pubspec.yaml 03-audio-rag-vector-search/pubspec.yaml
RUN printf 'name: soundstage_audio_rag_docker_workspace\npublish_to: none\nenvironment:\n  sdk: ^3.8.0\nworkspace:\n  - 01-dsp-web-audio/dsp_alignment\n  - 03-audio-rag-vector-search\n' > pubspec.yaml && \
    dart pub get

COPY 01-dsp-web-audio/dsp_alignment 01-dsp-web-audio/dsp_alignment
COPY 03-audio-rag-vector-search 03-audio-rag-vector-search
RUN dart pub get --offline && \
    dart compile exe 03-audio-rag-vector-search/bin/server.dart -o /app/server

FROM scratch
COPY --from=build /runtime/ /
COPY --from=build /app/server /app/server
EXPOSE 8080
ENTRYPOINT ["/app/server"]
