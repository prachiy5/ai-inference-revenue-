#!/usr/bin/env bash
# Proves the incremental model handles late-arriving data correctly.
#   1. Build from an older extract (as if it were Nov 20).
#   2. Load the newer extract, which includes events for days that were already built.
#   3. Run dbt build again: fct_usage_daily runs incrementally.
#   4. The singular test assert_incremental_usage_matches_full_rebuild must pass.
set -euo pipefail
cd "$(dirname "$0")/.."
export DBT_PROFILES_DIR="${DBT_PROFILES_DIR:-.}"
export DBT_DUCKDB_PATH="${DBT_DUCKDB_PATH:-kestrel_incremental_check.duckdb}"
rm -f "$DBT_DUCKDB_PATH"

echo "== Step 1: build from the Nov 20 extract"
python scripts/generate_data.py --extract-at 2026-11-20
dbt build --quiet

echo "== Step 2: load the Dec 8 extract (adds new and late events)"
python scripts/generate_data.py
echo "== Step 3: incremental run"
dbt build --select fct_usage_daily+ --quiet

echo "== Step 4: incremental result must equal a full rebuild"
dbt test --select assert_incremental_usage_matches_full_rebuild

rm -f "$DBT_DUCKDB_PATH"
echo "Incremental check passed."
