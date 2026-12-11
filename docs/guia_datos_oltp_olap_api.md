# Guía de Carga de Datos, API PTAX y Modelo Analítico (`olist_olap`)

Este documento registra el proceso completo para cargar la base transaccional Olist en PostgreSQL, enriquecerla con cotizaciones históricas oficiales **BRL → USD** desde la API del Banco Central de Brasil y construir el modelo analítico `olist_olap`.

---

## 1. Estructura de archivos del pipeline de datos

| Archivo | Rol |
|---|---|
| `sql/01_create_oltp_schema.sql` | Crea las 9 tablas normalizadas de Olist en `public` (PKs, FKs y tipos exactos). |
| `sql/02_load_oltp_data.sql` | Carga masiva (`COPY`) de los 9 CSVs de `raw_dataset/` y crea índice en `geolocation`. |
| `sql/02b_load_fx_rates.sql` | Crea y carga `public.exchange_rates_brl_usd` con los datos descargados de la API. |
| `sql/03_explore_oltp.sql` | Consultas exploratorias documentadas (resultados y decisiones que fundamentan el modelo). |
| `sql/04_create_olist_olap.sql` | Construye el modelo analítico completo en el esquema `olist_olap` y ejecuta la validación automática. |
| `scripts/fetch_fx_rates.py` | Descarga las cotizaciones PTAX (BRL/USD) del Banco Central de Brasil usando solo Python 3 estándar (sin `pip install`). |
| `scripts/load_oltp.sh` | Automatiza `docker cp` + `01_create_oltp_schema.sql` + `02_load_oltp_data.sql` + limpieza de temporales. |
| `scripts/load_fx_rates.sh` | Ejecuta `fetch_fx_rates.py`, carga `02b_load_fx_rates.sql` en Postgres y limpia temporales. |
| `scripts/build_olap.sh` | Ejecuta `04_create_olist_olap.sql` dentro del contenedor y muestra los resultados de validación. |

---

## 2. Proceso completo para cargar todo en PostgreSQL (Local y AWS EC2)

### Requisitos previos
- Archivo `.env` configurado en la raíz del proyecto (a partir de `.env.example`).
- Contenedores Docker levantados (`./scripts/deploy_containers.sh`) con `ecommerce_postgres` en estado `healthy`.

### Ejecución paso a paso (en Git Bash en Windows o SSH en EC2 Linux)

Si es la primera vez en Linux/EC2, asegurar permisos de ejecución:
```bash
chmod +x scripts/*.sh
```

Luego ejecutar los **3 scripts en orden**:

```bash
# 1. Crear tablas OLTP en `public` y cargar los 9 CSVs de Olist (~1,55M filas)
./scripts/load_oltp.sh

# 2. Consultar la API oficial del Banco Central de Brasil y cargar cotizaciones BRL/USD
./scripts/load_fx_rates.sh

# 3. Construir y validar el modelo analítico `olist_olap` (BRL + USD)
./scripts/build_olap.sh
```

### Resultado esperado de la validación automática final

Al terminar `./scripts/build_olap.sh`, PostgreSQL imprime una tabla de control cuyos valores deben coincidir exactamente:

| Control | Valor esperado | Qué valida |
|---|---:|---|
| `oltp_items` / `olap_fact_sales` | `112650` / `112650` | Cero pérdida ni duplicación de ítems. |
| `oltp_orders` / `olap_fact_orders` | `99441` / `99441` | Cero pérdida ni duplicación de pedidos. |
| `oltp_price_brl` / `olap_price_brl` | `13591643.70` / `13591643.70` | Suma monetaria en BRL exacta al centavo. |
| `olap_price_usd` | `4049327.40` | Total de ventas convertido a USD al tipo de cambio del día de compra. |
| `null_fx_dates` | `0` | Los 774 días de `dim_date` tienen cotización válida. |
| `null_price_usd` | `0` | Ningún ítem quedó sin conversión a dólares. |

> **Idempotencia:** los 3 scripts se pueden volver a ejecutar en cualquier momento sin errores. Si se agregan columnas nuevas en `04_create_olist_olap.sql` (sin renombrar las existentes), basta con correr `./scripts/build_olap.sh` y presionar **Sync database schema now** en Metabase.

---

## 3. Integración de la API del Banco Central de Brasil (PTAX)

- **Endpoint oficial (público, gratuito y sin API key):**  
  API Olinda PTAX — `CotacaoDolarPeriodo` (`https://olinda.bcb.gov.br/olinda/servico/PTAX/versao/v1/odata/...`).
- **Rango descargado:** `01/09/2016` a `31/10/2018` (**542 días hábiles**, 0 duplicados). Se comienza el 1 de septiembre (3 días antes de la primera compra el domingo `04/09/2016`) para garantizar un día hábil previo disponible.
- **Tasa utilizada:** `sell_rate` (`cotacaoVenda`), estándar oficial en Brasil para conversión BRL → USD. En el período varió entre **`3,0510`** (`16/02/2017`) y **`4,1879`** (`14/09/2018`), una suba del **+37,3%**.
- **Manejo de fines de semana y feriados (*Forward-Fill*):**  
  Los bancos no publican cotización sábados, domingos ni feriados, pero Olist vende 24/7. Al construir `olist_olap.dim_date`, un `LEFT JOIN LATERAL` busca la cotización más reciente con `rate_date <= date_key` y marca `is_fx_carried_forward = true` cuando el dato proviene de un día hábil anterior.
- **Compatibilidad Windows / Linux:** `scripts/fetch_fx_rates.py` no usa paquetes externos, y `scripts/load_fx_rates.sh` verifica que `python3 --version` responda antes de elegir el intérprete (evitando el alias vacío de Microsoft Store en Windows y usando `python3` nativo en Amazon Linux 2023).

---

## 4. Diseño del modelo analítico (`olist_olap`) y decisiones clave

### Por qué separamos en 2 tablas de hechos (doble estrella)
Durante la exploración (`sql/03_explore_oltp.sql`) comprobamos que **2.961 pedidos** tienen más de un medio de pago y **547 pedidos** tienen más de una reseña. Un `JOIN` directo entre `order_items` y `order_payments` multiplica filas (*fan-out*) e infla las ventas reales en **+617.471,64 BRL**.  
Por eso el modelo divide las granularidades en dos tablas de hechos que comparten las mismas dimensiones:

```text
                       dim_product
                            |
  dim_date ─────────── fact_sales ─────────── dim_seller
      |                     |
      └────── fact_orders ──┴── dim_customer
```

### Tablas de `olist_olap`

| Tabla | Tipo / Grano | Campos y transformaciones principales |
|---|---|---|
| `dim_date` | Dimensión (774 días continuos) | `date_key`, `year`, `quarter`, `month`, `month_name`, `year_month`, `weekday_name`, `is_weekend`, **`season_br`** (estaciones hemisferio sur), **`fx_brl_per_usd`**, `fx_usd_per_brl`, `fx_source_date`, `is_fx_carried_forward`. |
| `dim_product` | Dimensión (32.951 productos) | Desnormaliza `products` + traducciones con `LEFT JOIN`; resuelve 610 `NULL` (`unknown`) y 2 categorías sin traducción oficial (`pc_gamer`, `kitchen_portable_appliances`); agrega `product_volume_cm3`. |
| `dim_customer` | Dimensión (99.441 registros) | Conserva `customer_id` y `customer_unique_id` (96.096 personas reales para medir recompra), agrega `state_name`, `region_br` y coordenadas limpias (`avg_lat`, `avg_lng`) sin los 29 errores de geocodificación fuera de Brasil. |
| `dim_seller` | Dimensión (3.095 vendedores) | Agrega `state_name`, `region_br` y coordenadas promediadas limpias (`avg_lat`, `avg_lng`). |
| `fact_sales` | Hechos — **1 fila por ítem** (112.650 filas) | **Aditivas (`SUM`):** `price_brl`, `freight_brl` *(prorrateado por ítem, validado al 99,74%)*, `total_item_brl`, **`price_usd`**, **`freight_usd`**, **`total_item_usd`**. **No aditivas (`AVG`):** `fx_brl_per_usd`, `freight_pct`, **`distance_km`** (Haversine vendedor–cliente), `delivery_days`, `delay_days`, `is_late_delivery`, `delivery_time_bucket`, `review_score` *(para cruzar entregas y calificación por vendedor)*. |
| `fact_orders` | Hechos — **1 fila por pedido** (99.441 filas) | Agrega `order_payments` y última reseña por `order_id` sin *fan-out*: `items_count`, `items_price_brl`, `items_price_usd`, `total_payment_brl`, **`total_payment_usd`**, `primary_payment_type`, `max_installments`, `review_score`, `delivery_days`, `estimated_days`, `delay_days`, `is_late_delivery`, `delivery_time_bucket`. |

### Regla para consultas y dashboards (Metabase)
- Conservar todos los estados (`order_status`) en `olist_olap` permite medir tanto ventas como tasas de cancelación.
- En gráficos de **facturación, rankings y tiempos de entrega**, aplicar el filtro **`order_status = 'delivered'`** (96.478 pedidos, ~97% del total).
