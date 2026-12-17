#!/usr/bin/env bash
# Starts the pipeline, waits for it, then compares audited rows with the source files.
set -euo pipefail
cd "$(dirname "$0")/.."
RG="${RG:-rg-metadata-ingestion}"
API="api-version=2018-06-01"
out() { az deployment group show -g "$RG" -n ingest --query "properties.outputs.$1.value" -o tsv; }
FACTORY=$(out factoryId); STORAGE=$(out storageAccountName)
BASE="https://management.azure.com$FACTORY"

RUN=$(az rest --method post --url "$BASE/pipelines/pl_ingest_from_metadata/createRun?$API" --query runId -o tsv)
echo "Run started"
while :; do
  STATUS=$(az rest --method get --url "$BASE/pipelineruns/$RUN?$API" --query status -o tsv)
  echo "  $STATUS"
  case "$STATUS" in Succeeded|Failed|Cancelled) break;; esac
  sleep 15
done
if [ "$STATUS" != Succeeded ]; then
  az rest --method get --url "$BASE/pipelineruns/$RUN?$API" --query message -o tsv
  exit 1
fi

TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
BAD=0
printf '\n%-12s %10s %10s  %s\n' source expected silver result
for NAME in $(jq -r '.[] | select(.enabled) | .name' config/sources.json); do
  URL=$(jq -r --arg n "$NAME" '.[] | select(.name==$n) | .relative_url' config/sources.json)
  EXPECTED=$(curl -fsSL "https://raw.githubusercontent.com/$URL" | python3 -c 'import csv,sys; print(sum(1 for r in csv.reader(sys.stdin) if r))')
  az storage blob download --account-name "$STORAGE" --container-name audit --name "$RUN/$NAME.json" \
    --file "$TMP/$NAME.json" --auth-mode login --no-progress --only-show-errors --output none
  GOT=$(jq .rows_to_silver "$TMP/$NAME.json")
  if [ "$GOT" = "$EXPECTED" ]; then R=OK; else R=MISMATCH; BAD=1; fi
  printf '%-12s %10s %10s  %s\n' "$NAME" "$EXPECTED" "$GOT" "$R"
done
exit $BAD
