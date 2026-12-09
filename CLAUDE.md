# skynet-platform

## CI (`.github/workflows/pr-checks.yaml`, `scripts/ci/checks.sh`)
- Only GitHub-owned actions are allowed (`terraform/github`). Pin each to a full commit SHA with the tag in a comment.
- Other tools are binaries downloaded in `checks.sh`, pinned by version and sha256. Bump both by hand.
- Trivy stays on v0.69.3 (known-safe). Never v0.69.4.
- One matrix job per check (`checks.sh <check>`); `report` posts one PR comment and fails if any check did. Add a check in both the matrix and the script.
- Exceptions need a written reason: `.gitleaks.toml`, `#trivy:ignore` in Terraform.
- Gating: any failed check. Trivy gates on HIGH/CRITICAL; all severities go to code scanning.
- The workflow never deploys; Argo CD does.

## Authorship
- Always mark generated work: commits end with the `Co-Authored-By: Claude` line, PR descriptions with `Generated with [Claude Code](https://claude.com/claude-code)`.
- Code owner: `@francesco2323` (`.github/CODEOWNERS`).
