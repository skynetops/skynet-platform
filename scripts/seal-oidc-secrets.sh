#!/usr/bin/env bash
# Creates SealedSecrets for Dex + Argo CD OIDC. Secrets are read from the
# terminal (not echoed), sealed with the cluster's public key, and only the
# encrypted output is written into gitops/. Nothing plain-text touches disk.
set -euo pipefail
cd "$(dirname "$0")/.."
export KUBECONFIG="${KUBECONFIG:-$HOME/.kube/kind-local.yaml}"
OUT=gitops/platform/secrets
CTRL=(--controller-name sealed-secrets-controller --controller-namespace kube-system --format yaml)

# Non-interactive: export GH_ID and GH_SECRET first. Otherwise prompt.
if [ -z "${GH_ID:-}" ]; then read -r -p "GitHub OAuth app Client ID: " GH_ID; fi
if [ -z "${GH_SECRET:-}" ]; then read -r -s -p "GitHub OAuth app Client Secret (hidden): " GH_SECRET; echo; fi
ARGOCD_SECRET="$(openssl rand -hex 24)"

kubectl create secret generic dex-secrets -n dex \
  --from-literal=GITHUB_CLIENT_ID="$GH_ID" \
  --from-literal=GITHUB_CLIENT_SECRET="$GH_SECRET" \
  --from-literal=ARGOCD_CLIENT_SECRET="$ARGOCD_SECRET" \
  --dry-run=client -o yaml | kubeseal "${CTRL[@]}" > "$OUT/dex-secrets.yaml"

kubectl create secret generic argocd-oidc-secret -n argocd \
  --from-literal=clientSecret="$ARGOCD_SECRET" \
  --dry-run=client -o yaml \
  | kubectl label --local -f - app.kubernetes.io/part-of=argocd -o yaml \
  | kubeseal "${CTRL[@]}" > "$OUT/argocd-oidc-secret.yaml"

unset GH_SECRET ARGOCD_SECRET
echo "Wrote $OUT/dex-secrets.yaml and $OUT/argocd-oidc-secret.yaml (encrypted)."
