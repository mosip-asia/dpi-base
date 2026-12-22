#!/usr/bin/env bash
# ==============================================================================
# DPI Center — Repo-Local Terraform ADC Credential Setup (.credentials/adc.json)
# ==============================================================================
# Runs the standard gcloud flow and copies ADC into .credentials/adc.json:
#   1. gcloud auth login
#   2. gcloud config set project <quota-project>
#   3. gcloud auth application-default login
#   4. gcloud auth application-default set-quota-project <quota-project>
#   5. cp ~/.config/gcloud/application_default_credentials.json .credentials/adc.json
#
# Uses User ADC (authorized_user) or Service Account Impersonation
# (impersonated_service_account) — never long-lived static SA JSON keys.
#
# Usage:
#   ./scripts/setup_credentials.sh [OPTIONS]
# ==============================================================================

set -euo pipefail

readonly COLOR_GREEN="\033[0;32m"
readonly COLOR_RED="\033[0;31m"
readonly COLOR_RESET="\033[0m"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

OUTPUT_FILE="${REPO_ROOT}/.credentials/adc.json"
QUOTA_PROJECT=""
IMPERSONATE_SA=""
SKIP_LOGIN=false

print_help() {
  cat <<'EOF'
Usage:
  ./scripts/setup_credentials.sh [OPTIONS]

Options:
  -q, --quota-project <project-id>   Target project & quota project ID.
                                     Defaults to ${DOMAIN_NAME}-mgmt from root .env,
                                     otherwise base-mgmt.
      --skip-login                   Skip interactive gcloud auth login and
                                     application-default login (use existing session).
      --impersonate-sa <sa-email>    Pass --impersonate-service-account=<sa-email>
                                     to gcloud auth application-default login.
  -o, --output <path>                Override output path (default: .credentials/adc.json).
  -h, --help                         Show this help message and exit.

Examples:
  # Full setup for base-mgmt:
  ./scripts/setup_credentials.sh --quota-project base-mgmt

  # Already logged in — just set project/quota-project and copy ADC:
  ./scripts/setup_credentials.sh --skip-login --quota-project base-mgmt

  # With service account impersonation:
  ./scripts/setup_credentials.sh --quota-project base-mgmt \
    --impersonate-sa base-mgmt-terraform@base-mgmt.iam.gserviceaccount.com
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    -h|--help)
      print_help
      exit 0
      ;;
    -q|--quota-project)
      if [[ -z "${2:-}" ]]; then
        echo -e "${COLOR_RED}ERROR: $1 requires a project ID argument.${COLOR_RESET}" >&2
        exit 1
      fi
      QUOTA_PROJECT="$2"
      shift 2
      ;;
    --skip-login)
      SKIP_LOGIN=true
      shift
      ;;
    --impersonate-sa)
      if [[ -z "${2:-}" ]]; then
        echo -e "${COLOR_RED}ERROR: $1 requires a service account email argument.${COLOR_RESET}" >&2
        exit 1
      fi
      IMPERSONATE_SA="$2"
      shift 2
      ;;
    -o|--output)
      if [[ -z "${2:-}" ]]; then
        echo -e "${COLOR_RED}ERROR: $1 requires a file path argument.${COLOR_RESET}" >&2
        exit 1
      fi
      OUTPUT_FILE="$2"
      shift 2
      ;;
    *)
      echo -e "${COLOR_RED}ERROR: Unknown option '$1'. Use --help for usage.${COLOR_RESET}" >&2
      exit 1
      ;;
  esac
done

if [[ "${SKIP_LOGIN}" == "true" && -n "${IMPERSONATE_SA}" ]]; then
  echo -e "${COLOR_RED}ERROR: --skip-login cannot be combined with --impersonate-sa.${COLOR_RESET}" >&2
  exit 1
fi

if ! command -v gcloud >/dev/null 2>&1; then
  echo -e "${COLOR_RED}ERROR: gcloud CLI not found on PATH.${COLOR_RESET}" >&2
  exit 1
fi

# Resolve default quota project from root .env if not provided
if [[ -z "${QUOTA_PROJECT}" ]]; then
  ENV_DOMAIN=""
  if [[ -f "${REPO_ROOT}/.env" ]]; then
    ENV_DOMAIN="$(
      set -a
      # shellcheck disable=SC1091
      source "${REPO_ROOT}/.env" >/dev/null 2>&1 || true
      set +a
      printf '%s' "${DOMAIN_NAME:-}"
    )"
  fi
  if [[ -n "${ENV_DOMAIN}" ]]; then
    QUOTA_PROJECT="${ENV_DOMAIN}-mgmt"
  else
    QUOTA_PROJECT="base-mgmt"
  fi
fi

GLOBAL_ADC="${HOME}/.config/gcloud/application_default_credentials.json"

if [[ "${SKIP_LOGIN}" != "true" ]]; then
  gcloud auth login
fi

gcloud config set project "${QUOTA_PROJECT}"

if [[ "${SKIP_LOGIN}" != "true" ]]; then
  LOGIN_ARGS=("auth" "application-default" "login")
  if [[ -n "${IMPERSONATE_SA}" ]]; then
    LOGIN_ARGS+=("--impersonate-service-account=${IMPERSONATE_SA}")
  fi
  gcloud "${LOGIN_ARGS[@]}"
fi

if [[ ! -f "${GLOBAL_ADC}" ]]; then
  echo -e "${COLOR_RED}ERROR: ADC file not found at ${GLOBAL_ADC}.${COLOR_RESET}" >&2
  echo "Run './scripts/setup_credentials.sh --quota-project ${QUOTA_PROJECT}' without --skip-login." >&2
  exit 1
fi

gcloud auth application-default set-quota-project "${QUOTA_PROJECT}"

OUTPUT_DIR="$(dirname "${OUTPUT_FILE}")"
mkdir -p "${OUTPUT_DIR}"
chmod 700 "${OUTPUT_DIR}"
cp "${GLOBAL_ADC}" "${OUTPUT_FILE}"
chmod 600 "${OUTPUT_FILE}"

FILE_PERMS="$(stat -f '%Lp' "${OUTPUT_FILE}" 2>/dev/null || stat -c '%a' "${OUTPUT_FILE}" 2>/dev/null || echo "600")"

echo ""
echo "================================================================="
echo -e "${COLOR_GREEN}Repo-Local Terraform ADC Ready${COLOR_RESET}"
echo "================================================================="
echo "  Path            : ${OUTPUT_FILE}"
echo "  Quota Project   : ${QUOTA_PROJECT}"
echo "  Permissions     : ${FILE_PERMS}"
echo "================================================================="
