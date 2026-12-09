#!/usr/bin/env bash
# PR checks for skynet-platform (Linux amd64). Tools are pinned by version AND
# sha256. Every check runs even if an earlier one fails.
# Usage: checks.sh terraform|security
# Writes reports/summary.md (security also trivy.sarif); exits 1 if any check fails.
set -uo pipefail
cd "$(dirname "$0")/../.."
ROOT="$PWD"; OUT="$ROOT/reports"; BIN="$(mktemp -d)"
GROUP="${1:?usage: checks.sh terraform|security}"
case "$GROUP" in terraform|security) ;; *) echo "unknown group: $GROUP" >&2; exit 2 ;; esac
mkdir -p "$OUT"; export PATH="$BIN:$PATH"

# get <url> <sha256> <member>
get() {
  local f="$BIN/${1##*/}"
  curl -fsSL --retry 3 -o "$f" "$1" || return 1
  echo "$2  $f" | sha256sum -c --quiet - || return 1
  case "$f" in
    *.zip) unzip -oq "$f" "$3" -d "$BIN" ;;
    *)     tar -xzf "$f" -C "$BIN" "$3" ;;
  esac
}
GH=https://github.com
set -e   # a failed or tampered download stops the run
get $GH/aquasecurity/trivy/releases/download/v0.69.3/trivy_0.69.3_Linux-64bit.tar.gz 1816b632dfe529869c740c0913e36bd1629cb7688bd5634f4a858c1d57c88b75 trivy
get $GH/terraform-linters/tflint/releases/download/v0.66.0/tflint_linux_amd64.zip 22be11cadc25cd02401e94c0ccc91aa63467debb8485c2a755d98f4c0a9d1e2e tflint
get $GH/gitleaks/gitleaks/releases/download/v8.30.1/gitleaks_8.30.1_linux_x64.tar.gz 551f6fc83ea457d62a0d98237cbad105af8d557003051f41f3e7ca7b3f2470eb gitleaks
get $GH/yannh/kubeconform/releases/download/v0.8.0/kubeconform-linux-amd64.tar.gz 9bc2bffbf71f261128533edaf912153948b7ff238f9a531ae6d34466ec287883 kubeconform
get $GH/rhysd/actionlint/releases/download/v1.7.12/actionlint_1.7.12_linux_amd64.tar.gz 8aca8db96f1b94770f1b0d72b6dddcb1ebb8123cb3712530b08cc387b349a3d8 actionlint
get https://releases.hashicorp.com/terraform/1.15.5/terraform_1.15.5_linux_amd64.zip 702b2136af6728c8ff037f843dd2dbce2b7ad88786b7381d1d72aefa250f601c terraform
set +e

FAILED=0; ROWS=""; DETAILS=""
check() { # <name> <command...>
  local name="$1" log; shift
  log="$("$@" 2>&1)"; local rc=$?
  if [ $rc -eq 0 ]; then ROWS+="| $name | ✅ pass |"$'\n'; else
    FAILED=1; ROWS+="| $name | ❌ fail |"$'\n'
    DETAILS+=$'\n'"<details><summary>$name</summary>"$'\n\n```\n'"$(printf '%s' "$log" | tail -c 6000)"$'\n```\n</details>\n'
  fi
  printf '== %s (exit %s)\n%s\n' "$name" "$rc" "$log"
}

tf_validate() {
  local rc=0
  for d in terraform/*/; do
    echo "--- $d"
    TF_DATA_DIR="$(mktemp -d)" bash -c 'terraform -chdir="$1" init -backend=false -input=false -no-color -lockfile=readonly >/dev/null && terraform -chdir="$1" validate -no-color' _ "$d" || rc=1
  done
  return $rc
}
pins() {
  local bad
  bad=$(grep -rhE '^[[:space:]]*(-[[:space:]]+)?uses:' .github/ | grep -vE 'uses:[[:space:]]*(\./|[^@]+@[0-9a-f]{40}([[:space:]]|$))')
  [ -z "$bad" ] || { echo "Not pinned to a commit SHA:"; echo "$bad"; return 1; }
}
argocd_version() {
  local tf app
  tf=$(grep -A3 'variable "argocd_chart_version"' terraform/bootstrap/main.tf | sed -nE 's/.*default *= *"([^"]+)".*/\1/p')
  app=$(sed -nE 's/.*targetRevision: *([0-9]+\.[0-9]+\.[0-9]+).*/\1/p' gitops/apps/argocd.yaml)
  echo "terraform=$tf application=$app"; [ -n "$tf" ] && [ "$tf" = "$app" ]
}

TRIVY=(trivy fs --skip-dirs reports --skip-dirs '**/.terraform' --no-progress --skip-version-check)
FINDINGS=""
if [ "$GROUP" = terraform ]; then
  check "terraform fmt"      terraform fmt -check -recursive -diff -no-color terraform
  check "terraform validate" tf_validate
  check "tflint"             tflint --recursive --no-color
  check "argocd chart version in sync" argocd_version
else
  check "trivy (HIGH, CRITICAL)" "${TRIVY[@]}" --scanners misconfig,secret --severity HIGH,CRITICAL --exit-code 1 .
  check "gitleaks (history)" gitleaks git --redact --no-banner -v .
  # CRD kinds (Application, ClusterIssuer, ...) have no bundled schema and are skipped.
  check "kubeconform"        kubeconform -strict -ignore-missing-schemas -summary gitops/apps gitops/platform/secrets gitops/platform/cert-manager/issuers
  check "actionlint"         actionlint -no-color
  check "actions pinned"     pins

  # All severities: table in the PR comment, SARIF for annotations and the Security tab.
  "${TRIVY[@]}" --scanners misconfig,secret --format json --output "$OUT/trivy.json" . >/dev/null 2>&1 &&
    "${TRIVY[@]}" --scanners misconfig,secret --format sarif --output "$OUT/trivy.sarif" . >/dev/null 2>&1 ||
    { FAILED=1; ROWS+="| trivy report | ❌ fail |"$'\n'; }
  if [ -f "$OUT/trivy.json" ]; then
    FINDINGS="$(jq -r '
      [ .Results[]? | .Target as $t
        | ((.Misconfigurations // [])[] | {s: .Severity, id: .ID, at: "\($t):\(.CauseMetadata.StartLine // 0)", title: .Title}),
          ((.Secrets // [])[]           | {s: .Severity, id: .RuleID, at: "\($t):\(.StartLine)", title: .Title}) ]
      | sort_by({CRITICAL:0,HIGH:1,MEDIUM:2,LOW:3}[.s] // 4)
      | if length == 0 then "No findings."
        else "| Severity | ID | Location | Finding |\n|---|---|---|---|\n"
             + (map("| \(.s) | \(.id) | `\(.at)` | \(.title | gsub("\\|"; "/")) |") | join("\n"))
        end' "$OUT/trivy.json")"
  fi
fi

{
  echo "<!-- pr-checks:$GROUP -->"
  echo "## PR checks: $GROUP"; echo
  echo "| Check | Result |"; echo "|---|---|"
  printf '%s' "$ROWS"
  printf '%s' "$DETAILS"
  [ -z "$FINDINGS" ] || printf '\n### Trivy findings\n\n%s\n' "$FINDINGS"
} > "$OUT/summary.md"
exit $FAILED
