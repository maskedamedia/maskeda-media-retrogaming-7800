#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
for tool in swift swiftlint xcrun shellcheck gitleaks ruff ruby python3 npm; do
  command -v "$tool" >/dev/null || { echo "Missing $tool. See CONTRIBUTING.md" >&2; exit 1; }
done
if [[ ! -x node_modules/.bin/markdownlint-cli2 ]]; then
  echo "Run npm ci --ignore-scripts first" >&2
  exit 1
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/files"
if [[ -e .git ]]; then
  git ls-files --cached -z --others --exclude-standard > "$work/list"
  git diff --check
  git diff --cached --check
  if git rev-parse --verify HEAD >/dev/null 2>&1; then
    gitleaks git --redact --no-banner --log-opts=--all .
  fi
else
  echo "Source archive: scanning manifest files without Git history"
  tr '\n' '\0' < scripts/source-files.txt > "$work/list"
fi
python3 scripts/check-files.py "$work/files" < "$work/list"
python3 scripts/source-package.py
gitleaks dir --redact --no-banner "$work/files"
npm audit --audit-level=low

shells=()
docs=()
yaml=()
while IFS= read -r -d '' file; do
  case "$file" in
    *.sh) bash -n "$file"; shells+=("./$file") ;;
    *.md) docs+=("./$file") ;;
    *.yaml|*.yml) yaml+=("./$file") ;;
    *.plist) plutil -lint "$file" ;;
    *.png) sips -s format png "$file" --out "$work/icon.png" >/dev/null ;;
  esac
done < "$work/list"
shellcheck "${shells[@]}"
ruby -ryaml -e 'ARGV.each { |p| YAML.safe_load(File.read(p)) }' "${yaml[@]}"
if [[ -d .github/workflows ]]; then actionlint .github/workflows/*.yml; fi
make -n build build-release run package qa clean >/dev/null
node_modules/.bin/markdownlint-cli2 "${docs[@]}"
ruff format --check --no-cache scripts
ruff check --no-cache --extend-select S scripts
bash scripts/check-c.sh
xcrun swift-format lint --strict -r Sources Tests Package.swift scripts/icon.swift
swiftlint lint --quiet --no-cache --strict Sources Tests Package.swift scripts/icon.swift
swiftc -typecheck -warnings-as-errors scripts/icon.swift
swift build -Xswiftc -warnings-as-errors
swift test -Xswiftc -warnings-as-errors
