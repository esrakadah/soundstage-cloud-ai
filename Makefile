FLUTTER ?= fvm flutter
DART ?= fvm dart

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

.PHONY: web-build
web-build:
	cd 01-dsp-web-audio/web_audio_lab && $(FLUTTER) build web --release --no-web-resources-cdn

.PHONY: run-web
run-web:
	cd 01-dsp-web-audio/web_audio_lab && $(FLUTTER) run -d chrome
