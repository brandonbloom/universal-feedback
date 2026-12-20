.PHONY: contracts site test live serve
contracts:
	python3 contract.py
site:
	python3 build.py
	python3 handbook.py
serve: site
	python3 -m ufb serve
test: site
	python3 -m openapi_spec_validator spec/openapi.json
	python3 -m unittest discover -s tests -v
live: test
	python3 tests/live.py
	python3 tests/extension.py
