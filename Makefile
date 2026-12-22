.PHONY: contracts site extension references build test live serve
contracts:
	python3 contract.py
site:
	python3 build.py
	python3 handbook.py
extension:
	python3 extension/build.py
references:
	python3 references.py
	$(MAKE) site
build:
	go build -o bin/ufb ./cmd/ufb
serve: build site
	bin/ufb serve
test: site
	go test ./...
	python3 -m openapi_spec_validator spec/openapi.json spec/2026.12.20/openapi.json
	python3 -m unittest discover -s tests -v
live: build test extension
	python3 tests/live.py
	python3 tests/extension.py
