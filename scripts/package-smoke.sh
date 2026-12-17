#!/usr/bin/env bash
set -euo pipefail

tmpdir="$(mktemp -d "${TMPDIR:-/tmp}/secretshape-package-smoke.XXXXXX")"
trap 'rm -rf "$tmpdir"' EXIT

package_name="$(npm pack --silent --pack-destination "$tmpdir")"
package_tarball="$tmpdir/$package_name"

expected_package_files=(
  "package/demo/ci-secretshape-gate.sh"
  "package/demo/team-onboarding-secret-shapes.sh"
  "package/demo/validate-secret-docs.sh"
  "package/docs/promo/ci-secretshape-gate-video-brief.md"
  "package/docs/promo/social-hooks.md"
  "package/docs/tutorials/secret-docs-without-values.md"
  "package/docs/tutorials/team-onboarding-secret-shapes.md"
  "package/examples/basic/.env.example"
  "package/examples/basic/secretshape.yaml"
  "package/examples/team-onboarding/.env.example"
  "package/examples/team-onboarding/secretshape.yaml"
  "package/README.md"
  "package/LICENSE"
  "package/SECURITY.md"
  "package/CHANGELOG.md"
  "package/CONTRIBUTING.md"
  "package/scripts/smoke.sh"
)

excluded_package_files=(
  "package/.github/workflows/ci.yml"
  "package/test/cli.test.js"
  "package/node_modules/.package-lock.json"
)

package_files="$(tar -tzf "$package_tarball")"
for expected_file in "${expected_package_files[@]}"; do
  grep -Fqx "$expected_file" <<< "$package_files"
done
for excluded_file in "${excluded_package_files[@]}"; do
  if grep -Fqx "$excluded_file" <<< "$package_files"; then
    echo "unexpected file in package: $excluded_file" >&2
    exit 1
  fi
done

consumer="$tmpdir/consumer"
mkdir "$consumer"
cd "$consumer"
npm init --yes --silent >/dev/null
npm install --silent --ignore-scripts "$package_tarball"

cli="$consumer/node_modules/.bin/secretshape"
installed_package="$consumer/node_modules/secretshape"
basic="$installed_package/examples/basic"

node --input-type=module - "$installed_package" <<'NODE'
import assert from "node:assert/strict";
import { access, readFile } from "node:fs/promises";
import { join } from "node:path";

const packageDir = process.argv[2];
const manifest = JSON.parse(await readFile(join(packageDir, "package.json"), "utf8"));
assert.equal(typeof manifest.bin?.secretshape, "string", "secretshape bin target must be declared");
await access(join(packageDir, manifest.bin.secretshape));
for (const dependency of Object.keys(manifest.dependencies ?? {})) {
  await access(join(packageDir, "node_modules", dependency, "package.json"));
}
NODE

"$cli" --help > help.out
grep -q '^Usage:' help.out

"$cli" check --schema "$basic/secretshape.yaml" --example "$basic/.env.example" > check.out
grep -q '^secretshape: ok$' check.out

if "$cli" check --schema missing.yaml --example missing.env > invalid.out 2> invalid.err; then
  echo "expected invalid input to return non-zero" >&2
  exit 1
fi
test ! -s invalid.out
grep -q 'ENOENT' invalid.err

mkdir init
cd init
"$cli" init > init.out
grep -q '^created secretshape.yaml$' init.out
test -s secretshape.yaml

"$cli" docs --schema secretshape.yaml --out docs/secrets.md > docs.out
grep -q '^wrote docs/secrets.md$' docs.out
grep -q 'API_KEY' docs/secrets.md

cd "$installed_package"
mkdir "$tmpdir/demo-tmp"
for demo_script in demo/*.sh; do
  test -x "$demo_script"
  TMPDIR="$tmpdir/demo-tmp" bash "$demo_script"
done
