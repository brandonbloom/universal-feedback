#!/usr/bin/env bash
set -euo pipefail
# Only upload files made in this clean checkout. Never reuse a developer's dist.
test ! -e dist
command -v dot || { sudo apt-get update && sudo apt-get install -y graphviz; }
python -m pip install -r requirements-dev.txt
UFB_STATIC_SITE=1 make site
python -m unittest discover -s tests -p test_contract.py
