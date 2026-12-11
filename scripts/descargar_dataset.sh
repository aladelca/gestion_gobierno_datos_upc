#!/usr/bin/env bash
# Descarga el dataset público de Kaggle "retail-data-warehouse-source-data" y lo
# extrae en data/raw/retail-data-warehouse/extracted/ (ignorado por git).
# No necesita cuenta de Kaggle: usa el endpoint público de descarga.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEST="$ROOT/data/raw/retail-data-warehouse"
URL="https://www.kaggle.com/api/v1/datasets/download/abdelhadiawad/retail-data-warehouse-source-data"

mkdir -p "$DEST"
curl -fsSL -o "$DEST/retail-data-warehouse.zip" "$URL"
unzip -o -q "$DEST/retail-data-warehouse.zip" -d "$DEST/extracted"
echo "Archivos en $DEST/extracted:"
ls -l "$DEST/extracted"
