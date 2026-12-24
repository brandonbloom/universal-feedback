#!/usr/bin/env bash
# Attach the web SDK to a GitHub release, once for each version. A released version never changes.
set -euo pipefail
version=$(node -p 'require("./web/package.json").version')
tag="web-v$version"
releases=$(gh api --paginate "repos/$GITHUB_REPOSITORY/releases" --jq '.[].tag_name')
if grep -qxF "$tag" <<< "$releases"; then
  echo "$tag is already released. Raise the version in web/package.json to release again."
  exit
fi
node --test web/tests/*.test.js

out=$(mktemp -d)
npm pack ./web --ignore-scripts --pack-destination "$out"
package="$out/fulbloom-ufb-$version.tgz"

# Check the package itself, as an app would get it.
mkdir "$out/app"
npm install --prefix "$out/app" --ignore-scripts --no-audit --no-fund "$package"
(cd "$out/app" && node --input-type=module -e '
  import { readFile } from "node:fs/promises";
  const { exports } = JSON.parse(await readFile("node_modules/@fulbloom/ufb/package.json", "utf8"));
  for (const path of Object.keys(exports)) await import("@fulbloom/ufb" + path.slice(1));
')

gh release create "$tag" "$package" --repo "$GITHUB_REPOSITORY" --target "$GITHUB_SHA" --prerelease \
  --title "Web SDK $version" --notes "Install this exact version with npm:

\`\`\`sh
npm install --save-exact https://github.com/$GITHUB_REPOSITORY/releases/download/$tag/fulbloom-ufb-$version.tgz
\`\`\`

This is an alpha. Any version can change the API. See the [changelog](https://ufb.brandonbloom.name/changelog.html) and the [web guide](https://ufb.brandonbloom.name/web.html)."
