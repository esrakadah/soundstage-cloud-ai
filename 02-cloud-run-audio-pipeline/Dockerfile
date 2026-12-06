# Build a standalone native Dart AOT binary from the pure-Dart Stage 1 + Stage 2 packages.
FROM dart:3.12 AS build
WORKDIR /app

COPY 01-dsp-web-audio/dsp_alignment/pubspec.yaml 01-dsp-web-audio/dsp_alignment/pubspec.yaml
COPY 02-cloud-run-audio-pipeline/pubspec.yaml 02-cloud-run-audio-pipeline/pubspec.yaml
RUN printf 'name: soundstage_cloud_run_docker_workspace\npublish_to: none\nenvironment:\n  sdk: ^3.8.0\nworkspace:\n  - 01-dsp-web-audio/dsp_alignment\n  - 02-cloud-run-audio-pipeline\n' > pubspec.yaml && \
    dart pub get

COPY 01-dsp-web-audio/dsp_alignment 01-dsp-web-audio/dsp_alignment
COPY 02-cloud-run-audio-pipeline 02-cloud-run-audio-pipeline
RUN dart pub get --offline && \
    dart compile exe 02-cloud-run-audio-pipeline/bin/server.dart -o /app/server

FROM scratch
COPY --from=build /runtime/ /
COPY --from=build /app/server /app/server
# Cloud Run injects PORT; 8080 is the fallback.
EXPOSE 8080
ENTRYPOINT ["/app/server"]
