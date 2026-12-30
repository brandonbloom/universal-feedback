.PHONY: site extension references build cli test live serve
site:
	python3 build.py
	python3 handbook.py
extension:
	python3 extension/build.py
references:
	python3 references.py
	$(MAKE) site
build:
	go build -o bin/ufb-server ./cmd/ufb-server
cli:
	swift build -c release --package-path cli
	mkdir -p bin
	cp "$$(swift build -c release --package-path cli --show-bin-path)/ufb" bin/ufb
serve: build site
	bin/ufb-server serve
test: site
	go test ./...
	python3 -m openapi_spec_validator spec/openapi.json
	python3 -m unittest discover -s tests -v
live: build cli test extension
	python3 tests/live.py
	python3 tests/extension.py
