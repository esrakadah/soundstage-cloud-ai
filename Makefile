FLUTTER ?= fvm flutter
DART ?= fvm dart
PORT ?= 8080

DART_FILES = git ls-files -z --cached --others --exclude-standard '*.dart'

.PHONY: lint
lint: analyze format-check test

.PHONY: analyze
analyze:
	$(DART) analyze --fatal-infos

.PHONY: format-check
format-check:
	$(DART_FILES) | xargs -0 $(DART) format --output=none --set-exit-if-changed

.PHONY: format
format:
	$(DART_FILES) | xargs -0 $(DART) format

.PHONY: test
test:
	@echo "==> 01-dsp-web-audio/dsp_alignment"
	(cd 01-dsp-web-audio/dsp_alignment && $(DART) test --reporter expanded)
	@echo "==> 01-dsp-web-audio/web_audio_lab"
	(cd 01-dsp-web-audio/web_audio_lab && $(FLUTTER) test --reporter expanded)
	@echo "==> 02-cloud-run-audio-pipeline"
	(cd 02-cloud-run-audio-pipeline && $(DART) test --reporter expanded)

.PHONY: web-build
web-build:
	cd 01-dsp-web-audio/web_audio_lab && $(FLUTTER) build web --release --no-web-resources-cdn

.PHONY: run-web
run-web:
	cd 01-dsp-web-audio/web_audio_lab && $(FLUTTER) run -d chrome

.PHONY: aot-build
aot-build:
	mkdir -p 02-cloud-run-audio-pipeline/build
	cd 02-cloud-run-audio-pipeline && $(DART) compile exe bin/server.dart -o build/server

.PHONY: docker-build
docker-build:
	docker build -f 02-cloud-run-audio-pipeline/Dockerfile -t soundstage-audio-pipeline:local .

.PHONY: benchmark-local
benchmark-local:
	$(DART) run 02-cloud-run-audio-pipeline/tool/benchmark.dart --url http://127.0.0.1:$(PORT) --requests 30 --concurrency 4
