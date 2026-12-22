#!/usr/bin/env bash
# ==============================================================================
# DPI Center — Repository Leak & Secret Guard (read-only)
# ==============================================================================
# Scans staged files (default: --staged) or all tracked files (--all) for:
#   1. .gitignore regression on critical secret/state paths
#   2. Forbidden secret-shaped file paths (even if force-added with git add -f)
#   3. Secret/data patterns in file contents (prints file:line [rule] only,
#      never prints matched values or line contents)
#   4. CRLF line endings in staged files under base-kube-ops/ or base-vpn/
#   5. Optional gitleaks pass (if gitleaks is installed on PATH)
#
# Usage:
#   ./scripts/check_leaks.sh [--staged | --all]
#
# Opt-out for verified false positives:
#   Add an inline comment containing: leak-check: ignore
# ==============================================================================

set -euo pipefail

MODE="staged"
case "${1:-}" in
  ""|--staged)
    MODE="staged"
    ;;
  --all)
    MODE="all"
    ;;
  -h|--help)
    sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//'
    exit 0
    ;;
  *)
    echo "ERROR: Unknown option '$1'. Use --staged, --all, or --help." >&2
    exit 2
    ;;
esac

REPO_ROOT="$(git rev-parse --show-toplevel)"
cd "${REPO_ROOT}"

FAILED=0
pass() { echo "  PASS  $1"; }
fail() { echo "  FAIL  $1"; FAILED=1; }
info() { echo "  INFO  $1"; }

echo "=== DPI Center Leak Check (mode: ${MODE}) ==="

# ------------------------------------------------------------------------------
# 1. .gitignore regression check
# ------------------------------------------------------------------------------
echo "[1/5] .gitignore regression check"
IGNORE_FAIL=0
for path in \
  ".credentials/adc.json" \
  ".env" \
  "base-kube-ops/rancher/.env" \
  "base-vpn/netbird/.env" \
  "base-mgmt/terraform/terraform.tfvars" \
  "base-mgmt/terraform/terraform.tfstate" \
  "base-mgmt/terraform/plan.tfplan" \
  "base-mgmt/terraform/tfplan" \
  "base-mgmt/terraform/.terraform/x" \
  "base-kube-ops/.local/rancher-import.secret"; do
  if ! git check-ignore -q "${path}"; then
    fail "NOT ignored by .gitignore: ${path}"
    IGNORE_FAIL=1
  fi
done
if [[ ${IGNORE_FAIL} -eq 0 ]]; then
  pass "all critical secret/state paths are ignored"
fi

# ------------------------------------------------------------------------------
# Collect target files
# ------------------------------------------------------------------------------
FILES=()
if [[ "${MODE}" == "staged" ]]; then
  while IFS= read -r line; do
    [[ -n "${line}" ]] && FILES+=("${line}")
  done < <(git diff --cached --name-only --diff-filter=ACMR | tr -d '\r')
else
  while IFS= read -r line; do
    [[ -n "${line}" ]] && FILES+=("${line}")
  done < <(git ls-files | tr -d '\r')
fi

# ------------------------------------------------------------------------------
# 2. Forbidden file paths check
# ------------------------------------------------------------------------------
echo "[2/5] File path check"
BAD_PATHS=()
if [[ ${#FILES[@]} -gt 0 ]]; then
  for f in "${FILES[@]}"; do
    # Explicit safe template/example allowlist
    if [[ "${f}" =~ \.env\.(example|template)$ ]] \
      || [[ "${f}" =~ \.tfvars\.example$ ]] \
      || [[ "${f}" =~ management\.json\.template$ ]]; then
      continue
    fi
    if [[ "${f}" =~ (^|/)\.credentials/ ]] \
      || [[ "${f}" =~ (^|/)credentials\.json$ ]] \
      || [[ "${f}" =~ (^|/)client_secret[^/]*\.json$ ]] \
      || [[ "${f}" =~ (^|/)service-account[^/]*\.json$ ]] \
      || [[ "${f}" =~ application_default_credentials\.json$ ]] \
      || [[ "${f}" =~ (^|/)\.env$ ]] \
      || [[ "${f}" =~ \.env\.local$ ]] \
      || [[ "${f}" =~ \.env\.[^/]+$ ]] \
      || [[ "${f}" =~ \.tfstate($|\.) ]] \
      || [[ "${f}" =~ \.tfplan$ ]] \
      || [[ "${f}" =~ (^|/)tfplan$ ]] \
      || [[ "${f}" =~ (^|/)\.terraform/ ]] \
      || [[ "${f}" =~ \.tfvars$ ]] \
      || [[ "${f}" =~ \.(pem|key|p12|pfx|crt|csr)$ ]] \
      || [[ "${f}" =~ (^|/)id_(rsa|ed25519)(\.pub)?$ ]] \
      || [[ "${f}" =~ (^|/)acme\.json$ ]] \
      || [[ "${f}" =~ (^|/)management\.json$ ]] \
      || [[ "${f}" =~ kubeconfig ]] \
      || [[ "${f}" =~ (^|/)k3s\.yaml$ ]] \
      || [[ "${f}" =~ \.secret($|\.) ]]; then
      BAD_PATHS+=("${f}")
    fi
  done
fi

if [[ ${#BAD_PATHS[@]} -gt 0 ]]; then
  fail "forbidden secret-shaped file path(s) detected:"
  for bp in "${BAD_PATHS[@]}"; do
    echo "          ${bp}"
  done
else
  pass "no forbidden file paths (${#FILES[@]} file(s) checked)"
fi

# ------------------------------------------------------------------------------
# 3. Content pattern scan (never prints matched values or line content)
# ------------------------------------------------------------------------------
echo "[3/5] Content leak scan"
CONTENT_HITS=()

RULES=(
  'private-key|-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----'
  'gcp-billing-id|(^|[^0-9A-Za-z])[0-9A-F]{6}-[0-9A-F]{6}-[0-9A-F]{6}([^0-9A-Za-z]|$)'
  'google-oauth-secret|GOCSPX-[A-Za-z0-9_-]{10,}'
  'google-api-key|AIza[0-9A-Za-z_-]{35}'
  'google-refresh-token|1//[0-9A-Za-z_-]{30,}'
  'google-access-token|ya29\.[0-9A-Za-z_-]{20,}'
  'gcp-json-private-key|"private_key"[[:space:]]*:[[:space:]]*"[^"]+'
  'gcp-json-refresh-token|"refresh_token"[[:space:]]*:[[:space:]]*"[^"]+'
  'github-token|gh[pousr]_[A-Za-z0-9_]{20,}|github_pat_[A-Za-z0-9_]{20,}'
  'aws-access-key|AKIA[0-9A-Z]{16}'
  'netbird-pat|nbp_[A-Za-z0-9]{10,}'
  'rancher-import-token|/v3/import/[A-Za-z0-9]'
  'slack-token|xox[baprs]-[0-9A-Za-z-]{10,}'
)

if [[ ${#FILES[@]} -gt 0 ]]; then
  TMP_CONTENT="$(mktemp)"
  trap 'rm -f "${TMP_CONTENT}"' EXIT

  for f in "${FILES[@]}"; do
    # Skip scanning this script's own regex definitions when running --all
    if [[ "${f}" == "scripts/check_leaks.sh" ]]; then
      continue
    fi

    if [[ "${MODE}" == "staged" ]]; then
      if ! git show ":${f}" >"${TMP_CONTENT}" 2>/dev/null; then
        continue
      fi
    else
      if [[ ! -f "${f}" ]]; then
        continue
      fi
      cp "${f}" "${TMP_CONTENT}"
    fi

    # Skip empty or binary files
    if [[ ! -s "${TMP_CONTENT}" ]] || ! grep -Iq . "${TMP_CONTENT}"; then
      continue
    fi

    for rule_entry in "${RULES[@]}"; do
      rule_name="${rule_entry%%|*}"
      rule_regex="${rule_entry#*|}"
      while IFS= read -r hit_line; do
        [[ -n "${hit_line}" ]] && CONTENT_HITS+=("${f}:${hit_line} [${rule_name}]")
      done < <(
        grep -nE -e "${rule_regex}" "${TMP_CONTENT}" 2>/dev/null \
          | grep -v 'leak-check: ignore' \
          | cut -d: -f1 || true
      )
    done
  done
fi

if [[ ${#CONTENT_HITS[@]} -gt 0 ]]; then
  fail "potential secret/data leak(s) detected (values redacted):"
  for h in "${CONTENT_HITS[@]}"; do
    echo "          ${h}"
  done
else
  pass "no secret/data patterns matched (${#FILES[@]} file(s) scanned)"
fi

# ------------------------------------------------------------------------------
# 4. CRLF line endings check (staged mode, VM script directories)
# ------------------------------------------------------------------------------
echo "[4/5] Line endings check"
if [[ "${MODE}" == "staged" && ${#FILES[@]} -gt 0 ]]; then
  CRLF_FILES=()
  for f in "${FILES[@]}"; do
    if [[ "${f}" == base-kube-ops/* || "${f}" == base-vpn/* ]]; then
      eol_flag="$(git ls-files --eol -- "${f}" 2>/dev/null | tr -d '\r' | awk 'NR==1{print $1}')"
      if [[ "${eol_flag}" == "i/crlf" ]]; then
        CRLF_FILES+=("${f}")
      fi
    fi
  done
  if [[ ${#CRLF_FILES[@]} -gt 0 ]]; then
    fail "CRLF line endings staged under base-kube-ops/ or base-vpn/ (convert to LF):"
    for cf in "${CRLF_FILES[@]}"; do
      echo "          ${cf}"
    done
  else
    pass "no CRLF line endings staged under base-kube-ops/ or base-vpn/"
  fi
else
  pass "skipped (mode=${MODE})"
fi

# ------------------------------------------------------------------------------
# 5. Optional gitleaks pass (defense in depth)
# ------------------------------------------------------------------------------
echo "[5/5] Optional gitleaks check"
if command -v gitleaks >/dev/null 2>&1; then
  if [[ "${MODE}" == "staged" ]]; then
    if gitleaks protect --staged --redact --no-banner; then
      pass "gitleaks staged scan passed"
    else
      fail "gitleaks detected potential leak(s) in staged changes"
    fi
  else
    if gitleaks detect --no-git --redact --no-banner; then
      pass "gitleaks full scan passed"
    else
      fail "gitleaks detected potential leak(s) in repository"
    fi
  fi
else
  info "gitleaks not installed; relying on built-in checks (optional: brew install gitleaks)"
fi

echo
if [[ ${FAILED} -eq 0 ]]; then
  echo "RESULT: SAFE (0 failures)"
  exit 0
else
  echo "RESULT: BLOCKED (resolve the FAIL items above before committing)" >&2
  exit 1
fi
