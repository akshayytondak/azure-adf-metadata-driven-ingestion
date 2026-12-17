# 🏭 Metadata-driven ingestion with Azure Data Factory

[![ci](https://github.com/akshayytondak/azure-adf-metadata-driven-ingestion/actions/workflows/ci.yml/badge.svg)](https://github.com/akshayytondak/azure-adf-metadata-driven-ingestion/actions/workflows/ci.yml) ![Azure Data Factory](https://img.shields.io/badge/Azure%20Data%20Factory-0078D4?logo=microsoftazure&logoColor=white) ![Bicep](https://img.shields.io/badge/IaC-Bicep-0078D4) ![License](https://img.shields.io/badge/license-MIT-green)

One pipeline that loads any number of files. **To add a source, you edit a JSON file, not the pipeline.**

You can deploy it to your own Azure subscription from a browser in about 10 minutes.

```mermaid
flowchart LR
  C[config/sources.json] --> L[Lookup sources]
  L --> F[ForEach enabled source]
  W[(Public CSV over HTTPS)] --> B
  F --> B[Bronze: raw CSV, untouched]
  B --> S[Silver: typed Parquet]
  S --> A[Audit: one JSON per source per run]
  A --> Q{Enough rows?}
  Q -- no --> X[Fail the run]
  Q -- yes --> OK[Done]
```

## What you will learn
- Driving Data Factory from metadata with **Lookup → Filter → ForEach**
- Connecting Data Factory to ADLS Gen2 with a **managed identity**: storage keys are switched off and there are no secrets in the repo
- Keeping **raw** data untouched in bronze and writing **typed** Parquet to silver
- Writing an **audit record** straight from a pipeline with a Web activity
- Failing a load on purpose when too few rows arrive
- Deploying all of it with **Bicep**

## Run it yourself
You need an Azure subscription where you are **Owner** (the template assigns roles). Open [Azure Cloud Shell](https://shell.azure.com) in **Bash** mode, where every tool used here is already installed.

```bash
git clone https://github.com/akshayytondak/azure-adf-metadata-driven-ingestion
cd azure-adf-metadata-driven-ingestion

az account show --query name -o tsv     # check this is the subscription you want
export LOCATION=eastus                  # any region your subscription allows

./scripts/deploy.sh                     # resource group, storage, factory, pipeline
./scripts/run_and_verify.sh             # run the pipeline and check the row counts
./scripts/preview_silver.sh             # look at the Parquet schema and first rows
```

Output from a real run:

```
source         expected     silver  result
sales_2019         1201       1201  OK
sales_2020         2733       2733  OK
sales_2021        28784      28784  OK
```

To see it visually, open your factory in [Data Factory Studio](https://adf.azure.com) and look at **Monitor → Pipeline runs**.

## Clean up
```bash
./scripts/teardown.sh    # deletes the resource group and everything in it
```

**Cost:** you pay per pipeline run and for a few MB of storage. The daily trigger is created **stopped**, so nothing runs until you start it. Check [Data Factory pricing](https://azure.microsoft.com/pricing/details/data-factory/) for your region.

## Add your own source
Add an object to [`config/sources.json`](config/sources.json), then run `deploy.sh` again to upload it:

| Field | Meaning |
|---|---|
| `name` | Folder and file name in the lake (lowercase letters, digits, `_`) |
| `enabled` | `false` skips the source without deleting it |
| `relative_url` | Path after `https://raw.githubusercontent.com/` (change the base with the `sourceBaseUrl` Bicep parameter) |
| `min_rows` | The run fails if fewer rows than this arrive |
| `translator` | Column order, names and types. Leave a column out to drop it |

The sample files are comma-separated with **no header row**, so columns are matched by position. The sample mapping leaves out column 5 (`Email`), so personal data never reaches silver.

## Two things that caught me out
**Every Parquet column came out as text.** The row counts were perfect, but `OrderDate` and `UnitPrice` were strings. I had set the types only on the *sink* side of the mapping. For CSV to Parquet, the type had to be on the **source** side:

```json
{ "source": { "ordinal": 3, "type": "DateTime" }, "sink": { "name": "OrderDate", "type": "DateTime" } }
```

Matching row counts do not prove the data is right, so always look at the output schema too.

**"Location not allowed" errors.** Some subscriptions limit which regions you can use. List yours, then set `LOCATION` to one of them:

```bash
az policy assignment list --query "[].parameters.listOfAllowedLocations.value" -o json
```

## What is in the repo
| Path | Purpose |
|---|---|
| `infra/main.bicep` | Storage, factory, identity, roles, linked services, datasets, trigger |
| `adf/pl_ingest_from_metadata.json` | The pipeline |
| `config/sources.json` | The list of sources |
| `scripts/` | Deploy, run and verify, preview, tear down |
| `tests/` | Offline checks, run on every push |

## Ideas to extend it
- Load only new or changed files
- Add a gold layer with a star schema
- Send an alert when a run fails

## 👤 Author
**Akshay Tondak**, Microsoft Certified Trainer · [LinkedIn](https://www.linkedin.com/in/akshay-tondak)

Data: fictional Adventure Works sample sales from [fabric-medallion-sample-data](https://github.com/akshayytondak/fabric-medallion-sample-data).
