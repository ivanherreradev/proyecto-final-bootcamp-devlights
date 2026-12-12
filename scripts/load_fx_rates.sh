#!/bin/bash
set -e
export MSYS_NO_PATHCONV=1

PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CONTAINER_NAME="ecommerce_postgres"
TMP_CSV="tmp_bcb_ptax.csv"

cd "$PROJECT_ROOT"

if [ ! -f ".env" ]; then
    echo "ERROR: .env file not found."
    echo "Create it using .env.example as a template."
    exit 1
fi

set -a
source <(tr -d '\r' < .env)
set +a

# Detectar comando Python real disponible (evita el alias falso de Microsoft Store en Windows)
PYTHON_CMD=""
for candidate in python3 python; do
    if command -v "$candidate" >/dev/null 2>&1 && "$candidate" --version >/dev/null 2>&1; then
        PYTHON_CMD="$candidate"
        break
    fi
done

if [ -z "$PYTHON_CMD" ]; then
    echo "ERROR: Python 3 no está instalado en este equipo."
    exit 1
fi

echo "1/4 Descargando cotizaciones históricas BRL/USD desde API del Banco Central de Brasil..."
"$PYTHON_CMD" ./scripts/fetch_fx_rates.py --output "./$TMP_CSV"

echo "2/4 Copiando CSV y SQL de cotizaciones al contenedor $CONTAINER_NAME..."
docker exec "$CONTAINER_NAME" rm -rf /tmp/olist_fx
docker exec "$CONTAINER_NAME" mkdir -p /tmp/olist_fx
docker cp "./$TMP_CSV" "$CONTAINER_NAME:/tmp/olist_fx/bcb_ptax.csv"
docker cp ./sql/02b_load_fx_rates.sql "$CONTAINER_NAME:/tmp/olist_fx/02b_load_fx_rates.sql"

echo "3/4 Cargando public.exchange_rates_brl_usd..."
docker exec "$CONTAINER_NAME" psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" \
    -v ON_ERROR_STOP=1 -f /tmp/olist_fx/02b_load_fx_rates.sql

echo "4/4 Limpiando archivos temporales (local y contenedor)..."
rm -f "./$TMP_CSV"
docker exec "$CONTAINER_NAME" rm -rf /tmp/olist_fx

echo "Cotizaciones históricas BRL/USD cargadas con éxito."
