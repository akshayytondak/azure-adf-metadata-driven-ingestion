#!/usr/bin/env bash
# Deploys everything into ONE resource group in your current subscription.
set -euo pipefail
cd "$(dirname "$0")/.."
RG="${RG:-rg-metadata-ingestion}"
LOCATION="${LOCATION:-eastus}"

echo "Resource group: $RG ($LOCATION)"
az provider register --namespace Microsoft.DataFactory --wait
az provider register --namespace Microsoft.Storage --wait
az group create --name "$RG" --location "$LOCATION" --output none
az deployment group create --resource-group "$RG" --name ingest \
  --template-file infra/main.bicep --output none
STORAGE=$(az deployment group show -g "$RG" -n ingest --query properties.outputs.storageAccountName.value -o tsv)

echo "Uploading config (waits for the new role assignment to take effect)..."
for i in $(seq 1 20); do
  if az storage blob upload --account-name "$STORAGE" --container-name config \
      --name sources.json --file config/sources.json --overwrite --auth-mode login \
      --only-show-errors --output none 2>/tmp/upload.err; then
    echo "Deployed. Next: ./scripts/run_and_verify.sh"
    exit 0
  fi
  echo "  not ready yet ($i/20)"; sleep 15
done
cat /tmp/upload.err; exit 1
