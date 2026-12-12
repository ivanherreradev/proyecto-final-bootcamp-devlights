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

# Cargar variables de entorno desde .env (limpiando posibles saltos de línea CR)
set -a
source <(tr -d '\r' < .env)
set +a

echo "0/4 Descargando dataset desde S3..."
if [ -z "${S3_BUCKET:-}" ]; then
    echo "ERROR: S3_BUCKET no está definido en .env"
    exit 1
fi
aws s3 sync "s3://${S3_BUCKET}/raw_dataset" ./raw_dataset

echo "1/4 Copiando raw_dataset y scripts SQL al contenedor $CONTAINER_NAME..."
docker exec "$CONTAINER_NAME" rm -rf /tmp/olist_data /tmp/olist_sql
docker cp ./raw_dataset "$CONTAINER_NAME:/tmp/olist_data"
docker cp ./sql "$CONTAINER_NAME:/tmp/olist_sql"

echo "2/4 Creando tablas OLTP en public (01_create_oltp_schema.sql)..."
docker exec "$CONTAINER_NAME" psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" \
    -v ON_ERROR_STOP=1 -f /tmp/olist_sql/01_create_oltp_schema.sql

echo "3/4 Cargando los 9 CSVs en public (02_load_oltp_data.sql)..."
docker exec "$CONTAINER_NAME" psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" \
    -v ON_ERROR_STOP=1 -f /tmp/olist_sql/02_load_oltp_data.sql

echo "4/4 Limpiando archivos temporales del contenedor..."
docker exec "$CONTAINER_NAME" rm -rf /tmp/olist_data /tmp/olist_sql

echo "Carga OLTP en public finalizada con éxito."
