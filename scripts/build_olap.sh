#!/bin/bash
set -e
export MSYS_NO_PATHCONV=1

PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CONTAINER_NAME="ecommerce_postgres"

cd "$PROJECT_ROOT"

if [ ! -f ".env" ]; then
    echo "ERROR: .env file not found."
    echo "Create it using .env.example as a template."
    exit 1
fi

set -a
source <(tr -d '\r' < .env)
set +a

echo "1/3 Copiando script OLAP al contenedor $CONTAINER_NAME..."
docker exec "$CONTAINER_NAME" rm -rf /tmp/olist_sql
docker cp ./sql "$CONTAINER_NAME:/tmp/olist_sql"

echo "2/3 Construyendo esquema analítico olist_olap (04_create_olist_olap.sql)..."
docker exec "$CONTAINER_NAME" psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" \
    -v ON_ERROR_STOP=1 -f /tmp/olist_sql/04_create_olist_olap.sql

echo "3/3 Limpiando archivos temporales del contenedor..."
docker exec "$CONTAINER_NAME" rm -rf /tmp/olist_sql

echo "Esquema analítico olist_olap creado y validado con éxito."
