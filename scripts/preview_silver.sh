#!/usr/bin/env bash
# Shows the schema and first row of every Parquet file in silver.
set -euo pipefail
RG="${RG:-rg-metadata-ingestion}"
STORAGE=$(az deployment group show -g "$RG" -n ingest --query properties.outputs.storageAccountName.value -o tsv)
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
python3 -m venv "$TMP/venv"
"$TMP/venv/bin/pip" install --quiet --disable-pip-version-check pyarrow
for F in $(az storage fs file list --account-name "$STORAGE" --file-system silver --auth-mode login \
    --query '[?!isDirectory].name' -o tsv); do
  az storage blob download --account-name "$STORAGE" --container-name silver --name "$F" \
    --file "$TMP/f.parquet" --overwrite --auth-mode login --no-progress --only-show-errors --output none
  echo "== $F"
  "$TMP/venv/bin/python" - "$TMP/f.parquet" <<'PY'
import sys, pyarrow.parquet as pq
t = pq.read_table(sys.argv[1])
print(t.schema.to_string(show_schema_metadata=False))
print(f"{t.num_rows} rows, first: {t.slice(0, 1).to_pylist()[0]}")
PY
done
