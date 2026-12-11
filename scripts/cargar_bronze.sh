#!/usr/bin/env bash
# Sube cada CSV del dataset a su capa bronze (s3://retail-dw-bronze-<cuenta>/<dataset>/ingest_date=AAAA-MM-DD/).
# Requiere: infraestructura aplicada con Terraform, .env con credenciales y
# scripts/descargar_dataset.sh ejecutado. Bronze es inmutable: volver a subir
# el mismo archivo no hace nada.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/data/raw/retail-data-warehouse/extracted"
MEDALLION="${MEDALLION:-$ROOT/.claude/skills/medallion-s3/scripts/medallion.py}"

# archivo de origen -> dataset (prefijo del sistema de origen + nombre)
FILES=(
  "cust_info.csv:crm_cust_info"
  "prd_info.csv:crm_prd_info"
  "sales_details.csv:crm_sales_details"
  "CUST_AZ12.csv:erp_cust_az12"
  "LOC_A101.csv:erp_loc_a101"
  "PX_CAT_G1V2.csv:erp_px_cat_g1v2"
)

for entry in "${FILES[@]}"; do
  file="${entry%%:*}"
  dataset="${entry##*:}"
  python3 "$MEDALLION" --root "$ROOT" upload "$dataset" "$SRC/$file" "$@"
done
