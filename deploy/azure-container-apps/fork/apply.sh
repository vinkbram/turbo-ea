#!/usr/bin/env bash
# Apply containerapp.yaml to the fork's Container App (infra changes only;
# image updates go through .github/workflows/deploy-azure.yml).
#
#   IMAGE_TAG=sha-1234567 deploy/azure-container-apps/fork/apply.sh
#
# Secrets are read from the environment (SECRET_KEY, POSTGRES_PASSWORD,
# AZURE_STORAGE_CONNECTION_STRING). Any that are unset are copied from the
# running app, so re-applying never rotates them by accident. The rendered
# file holds secrets: it is written to a private temp file and removed on exit.
set -euo pipefail

# On Windows (Git Bash) the Azure CLI ends every -o tsv value with a carriage
# return, which would end up inside the copied secrets and URLs. tsv() strips it.
tsv() { "$@" | tr -d '\r'; }
# python3 on Windows is often only the Microsoft Store alias: PYTHON overrides.
PYTHON="${PYTHON:-python3}"

RG="${RG:-turboea-rg}"
APP="${APP:-turbo-ea}"
STORAGE_ACCOUNT="${STORAGE_ACCOUNT:-vinkbramstorage}"
FILE_SHARE="${FILE_SHARE:-turbo-ea-data}"
: "${IMAGE_TAG:?set IMAGE_TAG, e.g. sha-1234567}"
export IMAGE_TAG
export IMAGE_REPOSITORY="${IMAGE_REPOSITORY:-ghcr.io/vinkbram/turbo-ea}"
export PUBLIC_URL="${PUBLIC_URL:-https://$(tsv az containerapp show -g "$RG" -n "$APP" --query properties.configuration.ingress.fqdn -o tsv)}"
export POSTGRES_HOST="${POSTGRES_HOST:-vinkbram-pg.postgres.database.azure.com}"
export POSTGRES_DB="${POSTGRES_DB:-turboea}"
export POSTGRES_USER="${POSTGRES_USER:-pgadmin}"

# A secret's current value: the app secret if it is one, else the plain env
# value the pre-2.x single-container layout carried.
current() {
  local secret="$1" envname="$2" v
  v="$(tsv az containerapp secret show -g "$RG" -n "$APP" --secret-name "$secret" --query value -o tsv 2>/dev/null || true)"
  if [ -z "$v" ]; then
    v="$(tsv az containerapp show -g "$RG" -n "$APP" \
      --query "properties.template.containers[].env[?name=='$envname'].value | [] | [0]" -o tsv)"
  fi
  printf '%s' "$v"
}
export SECRET_KEY="${SECRET_KEY:-$(current secret-key SECRET_KEY)}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-$(current postgres-password POSTGRES_PASSWORD)}"
export AZURE_STORAGE_CONNECTION_STRING="${AZURE_STORAGE_CONNECTION_STRING:-$(current storage-connection-string AZURE_STORAGE_CONNECTION_STRING)}"
for v in SECRET_KEY POSTGRES_PASSWORD AZURE_STORAGE_CONNECTION_STRING; do
  [ -n "${!v}" ] || { echo "$v is empty; refusing to apply" >&2; exit 1; }
done

# /app/data: the file share and the environment's link to it (both idempotent).
KEY="$(tsv az storage account keys list -g "$RG" -n "$STORAGE_ACCOUNT" --query '[0].value' -o tsv)"
az storage share-rm create -g "$RG" --storage-account "$STORAGE_ACCOUNT" -n "$FILE_SHARE" \
  --quota 50 -o none 2>/dev/null || true
ENV_NAME="$(tsv az containerapp show -g "$RG" -n "$APP" --query properties.managedEnvironmentId -o tsv | sed 's|.*/||')"
az containerapp env storage set -g "$RG" -n "$ENV_NAME" --storage-name data \
  --azure-file-account-name "$STORAGE_ACCOUNT" --azure-file-account-key "$KEY" \
  --azure-file-share-name "$FILE_SHARE" --access-mode ReadWrite -o none

umask 077
RENDERED="$(mktemp)"
trap 'rm -f "$RENDERED"' EXIT
"$PYTHON" - "$(dirname "$0")/containerapp.yaml" "$RENDERED" <<'EOF'
import json, os, re, sys
src = open(sys.argv[1], encoding="utf-8").read()
# A placeholder that is a whole value becomes a JSON string, which is a valid
# YAML double-quoted scalar whatever characters it holds (secrets included).
out = re.sub(
    r"(: )\$\{([A-Z_]+)\}$",
    lambda m: m.group(1) + json.dumps(os.environ[m.group(2)]),
    src,
    flags=re.M,
)
# The rest sit inside a value (image references, URLs): plain characters only.
def inline(m):
    v = os.environ[m.group(1)]
    if not re.fullmatch(r"[A-Za-z0-9._:/-]+", v):
        sys.exit(f"{m.group(1)} has characters that are unsafe inside a YAML value")
    return v
out = re.sub(r"\$\{([A-Z_]+)\}", inline, out)
open(sys.argv[2], "w", encoding="utf-8").write(out)
EOF
az containerapp update -g "$RG" -n "$APP" --yaml "$RENDERED" -o none
az containerapp show -g "$RG" -n "$APP" \
  --query "{revision:properties.latestRevisionName,images:properties.template.containers[].image}" -o json
