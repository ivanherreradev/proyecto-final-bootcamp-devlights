-- =============================================================================
-- 04_create_olist_olap.sql
-- Crea el modelo analítico (doble estrella) en el esquema `olist_olap`
-- a partir de la base transaccional normalizada en `public` y las cotizaciones
-- históricas oficiales BRL/USD (PTAX - Banco Central de Brasil).
--
-- Por qué 2 tablas de hechos:
--   1) fact_sales  (grano: 1 ítem vendido = 112.650 filas):
--      Permite analizar ventas, fletes (en BRL y USD), productos, categorías,
--      vendedores y distancia en km sin perder detalle.
--   2) fact_orders (grano: 1 pedido = 99.441 filas):
--      Agrega order_payments y order_reviews a 1 fila por pedido, evitando
--      el error de duplicación (fan-out) que inflaba las ventas en +617 mil BRL.
--
-- Nota sobre la conversión BRL -> USD:
--   Se utiliza `sell_rate` (PTAX venta oficial del BCB). Para fines de semana
--   y feriados (cuando no opera el mercado cambiario), se aplica forward-fill
--   en `dim_date`: se asigna la última cotización hábil anterior.
-- =============================================================================

DROP SCHEMA IF EXISTS olist_olap CASCADE;
CREATE SCHEMA olist_olap;


-- =============================================================================
-- 1. DIMENSIONES
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1.1 dim_date: calendario diario continuo (sin huecos entre 2016-09 y 2018-10)
--     Incluye temporada de Brasil y cotización diaria BRL/USD con forward-fill.
-- -----------------------------------------------------------------------------
CREATE TABLE olist_olap.dim_date AS
WITH bounds AS (
    SELECT
        MIN(order_purchase_timestamp)::date AS min_date,
        MAX(order_purchase_timestamp)::date AS max_date
    FROM public.orders
),
dates AS (
    SELECT generate_series(min_date, max_date, INTERVAL '1 day')::date AS date_key
    FROM bounds
)
SELECT
    d.date_key,
    EXTRACT(YEAR FROM d.date_key)::int           AS year,
    EXTRACT(QUARTER FROM d.date_key)::int        AS quarter,
    'Q' || EXTRACT(QUARTER FROM d.date_key)::int AS quarter_label,
    EXTRACT(MONTH FROM d.date_key)::int          AS month,
    TO_CHAR(d.date_key, 'FMMonth')               AS month_name,
    TO_CHAR(d.date_key, 'YYYY-MM')               AS year_month,
    EXTRACT(DAY FROM d.date_key)::int            AS day,
    EXTRACT(DOW FROM d.date_key)::int            AS weekday,      -- 0 = domingo ... 6 = sábado
    TO_CHAR(d.date_key, 'FMDay')                 AS weekday_name,
    (EXTRACT(DOW FROM d.date_key) IN (0, 6))     AS is_weekend,
    -- Estaciones del año en Brasil (hemisferio sur)
    CASE
        WHEN (EXTRACT(MONTH FROM d.date_key) = 12 AND EXTRACT(DAY FROM d.date_key) >= 21)
          OR  EXTRACT(MONTH FROM d.date_key) IN (1, 2)
          OR (EXTRACT(MONTH FROM d.date_key) = 3  AND EXTRACT(DAY FROM d.date_key) <= 20) THEN 'Verano'
        WHEN (EXTRACT(MONTH FROM d.date_key) = 3  AND EXTRACT(DAY FROM d.date_key) >= 21)
          OR  EXTRACT(MONTH FROM d.date_key) IN (4, 5)
          OR (EXTRACT(MONTH FROM d.date_key) = 6  AND EXTRACT(DAY FROM d.date_key) <= 20) THEN 'Otoño'
        WHEN (EXTRACT(MONTH FROM d.date_key) = 6  AND EXTRACT(DAY FROM d.date_key) >= 21)
          OR  EXTRACT(MONTH FROM d.date_key) IN (7, 8)
          OR (EXTRACT(MONTH FROM d.date_key) = 9  AND EXTRACT(DAY FROM d.date_key) <= 22) THEN 'Invierno'
        ELSE 'Primavera'
    END AS season_br,
    -- Tipo de cambio oficial PTAX (BRL por 1 USD) con forward-fill
    fx.sell_rate                                 AS fx_brl_per_usd,
    ROUND((1.0 / fx.sell_rate)::numeric, 6)      AS fx_usd_per_brl,
    fx.rate_date                                 AS fx_source_date,
    (fx.rate_date < d.date_key)                  AS is_fx_carried_forward
FROM dates d
LEFT JOIN LATERAL (
    -- Busca la cotización más reciente cuya fecha sea <= al día del calendario
    SELECT
        er.rate_date,
        er.sell_rate
    FROM public.exchange_rates_brl_usd er
    WHERE er.rate_date <= d.date_key
    ORDER BY er.rate_date DESC
    LIMIT 1
) fx ON TRUE;

ALTER TABLE olist_olap.dim_date ADD PRIMARY KEY (date_key);


-- -----------------------------------------------------------------------------
-- 1.2 dim_product: desnormaliza products + product_category_name_translation
--     Usa LEFT JOIN para no perder los 610 NULL ni las 2 categorías sin traducción.
-- -----------------------------------------------------------------------------
CREATE TABLE olist_olap.dim_product AS
SELECT
    p.product_id,
    COALESCE(p.product_category_name, 'sin_categoria') AS category_pt,
    COALESCE(
        t.product_category_name_english,
        CASE p.product_category_name
            WHEN 'pc_gamer' THEN 'pc_gamer'
            WHEN 'portateis_cozinha_e_preparadores_de_alimentos' THEN 'kitchen_portable_appliances'
            ELSE 'unknown'
        END
    ) AS category_en,
    p.product_name_lenght        AS product_name_length,
    p.product_description_lenght AS product_description_length,
    p.product_photos_qty,
    p.product_weight_g,
    p.product_length_cm,
    p.product_height_cm,
    p.product_width_cm,
    (p.product_length_cm * p.product_height_cm * p.product_width_cm) AS product_volume_cm3
FROM public.products p
LEFT JOIN public.product_category_name_translation t
       ON p.product_category_name = t.product_category_name;

ALTER TABLE olist_olap.dim_product ADD PRIMARY KEY (product_id);
CREATE INDEX idx_dim_product_category_en ON olist_olap.dim_product (category_en);


-- -----------------------------------------------------------------------------
-- 1.3 dim_customer: clientes + región/nombre de estado + geolocation limpia
--     Conserva customer_unique_id para medir clientes reales y recompra.
-- -----------------------------------------------------------------------------
CREATE TABLE olist_olap.dim_customer AS
WITH geo_clean AS (
    SELECT
        geolocation_zip_code_prefix AS zip_code_prefix,
        AVG(geolocation_lat)        AS avg_lat,
        AVG(geolocation_lng)        AS avg_lng
    FROM public.geolocation
    -- Excluimos las 29 filas con errores de geocodificación fuera de Brasil
    WHERE geolocation_lat BETWEEN -35.0 AND 6.0
      AND geolocation_lng BETWEEN -75.0 AND -32.0
    GROUP BY geolocation_zip_code_prefix
)
SELECT
    c.customer_id,
    c.customer_unique_id,
    c.customer_zip_code_prefix AS zip_code_prefix,
    INITCAP(c.customer_city)   AS city,
    c.customer_state           AS state,
    CASE c.customer_state
        WHEN 'AC' THEN 'Acre'                WHEN 'AL' THEN 'Alagoas'
        WHEN 'AP' THEN 'Amapá'               WHEN 'AM' THEN 'Amazonas'
        WHEN 'BA' THEN 'Bahia'               WHEN 'CE' THEN 'Ceará'
        WHEN 'DF' THEN 'Distrito Federal'    WHEN 'ES' THEN 'Espírito Santo'
        WHEN 'GO' THEN 'Goiás'               WHEN 'MA' THEN 'Maranhão'
        WHEN 'MT' THEN 'Mato Grosso'         WHEN 'MS' THEN 'Mato Grosso do Sul'
        WHEN 'MG' THEN 'Minas Gerais'        WHEN 'PA' THEN 'Pará'
        WHEN 'PB' THEN 'Paraíba'             WHEN 'PR' THEN 'Paraná'
        WHEN 'PE' THEN 'Pernambuco'          WHEN 'PI' THEN 'Piauí'
        WHEN 'RJ' THEN 'Rio de Janeiro'      WHEN 'RN' THEN 'Rio Grande do Norte'
        WHEN 'RS' THEN 'Rio Grande do Sul'   WHEN 'RO' THEN 'Rondônia'
        WHEN 'RR' THEN 'Roraima'             WHEN 'SC' THEN 'Santa Catarina'
        WHEN 'SP' THEN 'São Paulo'           WHEN 'SE' THEN 'Sergipe'
        WHEN 'TO' THEN 'Tocantins'
        ELSE c.customer_state
    END AS state_name,
    CASE c.customer_state
        WHEN 'AC' THEN 'Norte'        WHEN 'AP' THEN 'Norte'        WHEN 'AM' THEN 'Norte'
        WHEN 'PA' THEN 'Norte'        WHEN 'RO' THEN 'Norte'        WHEN 'RR' THEN 'Norte' WHEN 'TO' THEN 'Norte'
        WHEN 'AL' THEN 'Nordeste'     WHEN 'BA' THEN 'Nordeste'     WHEN 'CE' THEN 'Nordeste'
        WHEN 'MA' THEN 'Nordeste'     WHEN 'PB' THEN 'Nordeste'     WHEN 'PE' THEN 'Nordeste'
        WHEN 'PI' THEN 'Nordeste'     WHEN 'RN' THEN 'Nordeste'     WHEN 'SE' THEN 'Nordeste'
        WHEN 'DF' THEN 'Centro-Oeste' WHEN 'GO' THEN 'Centro-Oeste'
        WHEN 'MT' THEN 'Centro-Oeste' WHEN 'MS' THEN 'Centro-Oeste'
        WHEN 'ES' THEN 'Sudeste'      WHEN 'MG' THEN 'Sudeste'
        WHEN 'RJ' THEN 'Sudeste'      WHEN 'SP' THEN 'Sudeste'
        WHEN 'PR' THEN 'Sul'          WHEN 'RS' THEN 'Sul'          WHEN 'SC' THEN 'Sul'
        ELSE 'Otra'
    END AS region_br,
    g.avg_lat,
    g.avg_lng
FROM public.customers c
LEFT JOIN geo_clean g
       ON c.customer_zip_code_prefix = g.zip_code_prefix;

ALTER TABLE olist_olap.dim_customer ADD PRIMARY KEY (customer_id);
CREATE INDEX idx_dim_customer_unique_id ON olist_olap.dim_customer (customer_unique_id);
CREATE INDEX idx_dim_customer_state     ON olist_olap.dim_customer (state);


-- -----------------------------------------------------------------------------
-- 1.4 dim_seller: vendedores + región/nombre de estado + geolocation limpia
-- -----------------------------------------------------------------------------
CREATE TABLE olist_olap.dim_seller AS
WITH geo_clean AS (
    SELECT
        geolocation_zip_code_prefix AS zip_code_prefix,
        AVG(geolocation_lat)        AS avg_lat,
        AVG(geolocation_lng)        AS avg_lng
    FROM public.geolocation
    WHERE geolocation_lat BETWEEN -35.0 AND 6.0
      AND geolocation_lng BETWEEN -75.0 AND -32.0
    GROUP BY geolocation_zip_code_prefix
)
SELECT
    s.seller_id,
    s.seller_zip_code_prefix AS zip_code_prefix,
    INITCAP(s.seller_city)   AS city,
    s.seller_state           AS state,
    CASE s.seller_state
        WHEN 'AC' THEN 'Acre'                WHEN 'AL' THEN 'Alagoas'
        WHEN 'AP' THEN 'Amapá'               WHEN 'AM' THEN 'Amazonas'
        WHEN 'BA' THEN 'Bahia'               WHEN 'CE' THEN 'Ceará'
        WHEN 'DF' THEN 'Distrito Federal'    WHEN 'ES' THEN 'Espírito Santo'
        WHEN 'GO' THEN 'Goiás'               WHEN 'MA' THEN 'Maranhão'
        WHEN 'MT' THEN 'Mato Grosso'         WHEN 'MS' THEN 'Mato Grosso do Sul'
        WHEN 'MG' THEN 'Minas Gerais'        WHEN 'PA' THEN 'Pará'
        WHEN 'PB' THEN 'Paraíba'             WHEN 'PR' THEN 'Paraná'
        WHEN 'PE' THEN 'Pernambuco'          WHEN 'PI' THEN 'Piauí'
        WHEN 'RJ' THEN 'Rio de Janeiro'      WHEN 'RN' THEN 'Rio Grande do Norte'
        WHEN 'RS' THEN 'Rio Grande do Sul'   WHEN 'RO' THEN 'Rondônia'
        WHEN 'RR' THEN 'Roraima'             WHEN 'SC' THEN 'Santa Catarina'
        WHEN 'SP' THEN 'São Paulo'           WHEN 'SE' THEN 'Sergipe'
        WHEN 'TO' THEN 'Tocantins'
        ELSE s.seller_state
    END AS state_name,
    CASE s.seller_state
        WHEN 'AC' THEN 'Norte'        WHEN 'AP' THEN 'Norte'        WHEN 'AM' THEN 'Norte'
        WHEN 'PA' THEN 'Norte'        WHEN 'RO' THEN 'Norte'        WHEN 'RR' THEN 'Norte' WHEN 'TO' THEN 'Norte'
        WHEN 'AL' THEN 'Nordeste'     WHEN 'BA' THEN 'Nordeste'     WHEN 'CE' THEN 'Nordeste'
        WHEN 'MA' THEN 'Nordeste'     WHEN 'PB' THEN 'Nordeste'     WHEN 'PE' THEN 'Nordeste'
        WHEN 'PI' THEN 'Nordeste'     WHEN 'RN' THEN 'Nordeste'     WHEN 'SE' THEN 'Nordeste'
        WHEN 'DF' THEN 'Centro-Oeste' WHEN 'GO' THEN 'Centro-Oeste'
        WHEN 'MT' THEN 'Centro-Oeste' WHEN 'MS' THEN 'Centro-Oeste'
        WHEN 'ES' THEN 'Sudeste'      WHEN 'MG' THEN 'Sudeste'
        WHEN 'RJ' THEN 'Sudeste'      WHEN 'SP' THEN 'Sudeste'
        WHEN 'PR' THEN 'Sul'          WHEN 'RS' THEN 'Sul'          WHEN 'SC' THEN 'Sul'
        ELSE 'Otra'
    END AS region_br,
    g.avg_lat,
    g.avg_lng
FROM public.sellers s
LEFT JOIN geo_clean g
       ON s.seller_zip_code_prefix = g.zip_code_prefix;

ALTER TABLE olist_olap.dim_seller ADD PRIMARY KEY (seller_id);
CREATE INDEX idx_dim_seller_state ON olist_olap.dim_seller (state);


-- =============================================================================
-- 2. TABLAS DE HECHOS
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 2.1 fact_sales (ESTRELLA PRINCIPAL DE VENTAS)
--     Granularidad: 1 fila por ítem vendido (112.650 filas).
--     Métricas aditivas (se suman): price_brl, freight_brl, total_item_brl,
--     price_usd, freight_usd, total_item_usd.
--     Métricas no aditivas (usar AVG): fx_brl_per_usd, freight_pct, distance_km,
--     delivery_days, delay_days y review_score.
-- -----------------------------------------------------------------------------
CREATE TABLE olist_olap.fact_sales AS
WITH reviews_dedup AS (
    -- Tomamos la última reseña de cada pedido (evita duplicación en los 547 pedidos con >1 reseña)
    SELECT DISTINCT ON (order_id)
        order_id,
        review_score
    FROM public.order_reviews
    ORDER BY order_id, review_creation_date DESC, review_id DESC
),
base AS (
    SELECT
        oi.order_id,
        oi.order_item_id,
        o.order_purchase_timestamp::date                                        AS purchase_date,
        o.customer_id,
        oi.product_id,
        oi.seller_id,
        o.order_status,
        -- Importes en reales (BRL)
        oi.price                                                                AS price_brl,
        oi.freight_value                                                        AS freight_brl,
        (oi.price + oi.freight_value)::numeric(10, 2)                           AS total_item_brl,
        -- Importes convertidos a dólares (USD) al tipo de cambio PTAX del día de compra
        dd.fx_brl_per_usd,
        ROUND((oi.price / dd.fx_brl_per_usd)::numeric, 2)                       AS price_usd,
        ROUND((oi.freight_value / dd.fx_brl_per_usd)::numeric, 2)               AS freight_usd,
        ROUND(((oi.price + oi.freight_value) / dd.fx_brl_per_usd)::numeric, 2)  AS total_item_usd,
        ROUND((oi.freight_value / NULLIF(oi.price, 0)) * 100, 2)                AS freight_pct,
        -- Distancia en km entre vendedor y cliente (fórmula de Haversine)
        CASE
            WHEN dc.avg_lat IS NOT NULL AND ds.avg_lat IS NOT NULL THEN
                ROUND((
                    6371.0 * 2.0 * ASIN(LEAST(1.0, SQRT(
                        POWER(SIN(RADIANS(dc.avg_lat - ds.avg_lat) / 2.0), 2) +
                        COS(RADIANS(ds.avg_lat)) * COS(RADIANS(dc.avg_lat)) *
                        POWER(SIN(RADIANS(dc.avg_lng - ds.avg_lng) / 2.0), 2)
                    )))
                )::numeric, 2)
            ELSE NULL
        END AS distance_km,
        -- Tiempos de entrega del pedido (para analizar desempeño por vendedor)
        CASE
            WHEN o.order_delivered_customer_date IS NOT NULL THEN
                ROUND((EXTRACT(EPOCH FROM (o.order_delivered_customer_date - o.order_purchase_timestamp)) / 86400.0)::numeric, 2)
            ELSE NULL
        END AS delivery_days,
        CASE
            WHEN o.order_delivered_customer_date IS NOT NULL THEN
                ROUND((EXTRACT(EPOCH FROM (o.order_delivered_customer_date - o.order_estimated_delivery_date)) / 86400.0)::numeric, 2)
            ELSE NULL
        END AS delay_days,
        CASE
            WHEN o.order_delivered_customer_date IS NULL THEN NULL
            WHEN o.order_delivered_customer_date > o.order_estimated_delivery_date THEN TRUE
            ELSE FALSE
        END AS is_late_delivery,
        r.review_score
    FROM public.order_items           oi
    JOIN public.orders                o  ON oi.order_id                       = o.order_id
    JOIN olist_olap.dim_date          dd ON o.order_purchase_timestamp::date  = dd.date_key
    LEFT JOIN olist_olap.dim_customer dc ON o.customer_id                     = dc.customer_id
    LEFT JOIN olist_olap.dim_seller   ds ON oi.seller_id                      = ds.seller_id
    LEFT JOIN reviews_dedup           r  ON oi.order_id                       = r.order_id
)
SELECT
    base.*,
    CASE
        WHEN delivery_days IS NULL THEN 'Sin entrega'
        WHEN delivery_days <= 5    THEN '0-5 días'
        WHEN delivery_days <= 10   THEN '6-10 días'
        WHEN delivery_days <= 20   THEN '11-20 días'
        WHEN delivery_days <= 30   THEN '21-30 días'
        ELSE '+30 días'
    END AS delivery_time_bucket
FROM base;

ALTER TABLE olist_olap.fact_sales ADD PRIMARY KEY (order_id, order_item_id);
ALTER TABLE olist_olap.fact_sales ADD CONSTRAINT fk_fact_sales_date     FOREIGN KEY (purchase_date) REFERENCES olist_olap.dim_date(date_key);
ALTER TABLE olist_olap.fact_sales ADD CONSTRAINT fk_fact_sales_customer FOREIGN KEY (customer_id)   REFERENCES olist_olap.dim_customer(customer_id);
ALTER TABLE olist_olap.fact_sales ADD CONSTRAINT fk_fact_sales_product  FOREIGN KEY (product_id)    REFERENCES olist_olap.dim_product(product_id);
ALTER TABLE olist_olap.fact_sales ADD CONSTRAINT fk_fact_sales_seller   FOREIGN KEY (seller_id)     REFERENCES olist_olap.dim_seller(seller_id);

CREATE INDEX idx_fact_sales_purchase_date ON olist_olap.fact_sales (purchase_date);
CREATE INDEX idx_fact_sales_customer_id   ON olist_olap.fact_sales (customer_id);
CREATE INDEX idx_fact_sales_product_id    ON olist_olap.fact_sales (product_id);
CREATE INDEX idx_fact_sales_seller_id     ON olist_olap.fact_sales (seller_id);
CREATE INDEX idx_fact_sales_status        ON olist_olap.fact_sales (order_status);


-- -----------------------------------------------------------------------------
-- 2.2 fact_orders (ESTRELLA DE PEDIDOS, PAGOS Y LOGÍSTICA)
--     Granularidad: 1 fila por pedido (99.441 filas).
--     Agrega pagos y reseñas por order_id para evitar fan-out al analizar
--     medios de pago, cuotas, entregas por estado y review_score global.
-- -----------------------------------------------------------------------------
CREATE TABLE olist_olap.fact_orders AS
WITH items_agg AS (
    SELECT
        order_id,
        COUNT(*)                                   AS items_count,
        SUM(price)::numeric(12, 2)                 AS items_price_brl,
        SUM(freight_value)::numeric(12, 2)         AS items_freight_brl,
        SUM(price + freight_value)::numeric(12, 2) AS items_total_brl
    FROM public.order_items
    GROUP BY order_id
),
payments_agg AS (
    SELECT
        order_id,
        SUM(payment_value)::numeric(12, 2) AS total_payment_brl,
        COUNT(*)                           AS payment_rows_count,
        MAX(payment_installments)          AS max_installments
    FROM public.order_payments
    GROUP BY order_id
),
primary_payment AS (
    SELECT DISTINCT ON (order_id)
        order_id,
        payment_type AS primary_payment_type
    FROM public.order_payments
    ORDER BY order_id, payment_value DESC, payment_sequential ASC
),
reviews_dedup AS (
    SELECT DISTINCT ON (order_id)
        order_id,
        review_score
    FROM public.order_reviews
    ORDER BY order_id, review_creation_date DESC, review_id DESC
),
base AS (
    SELECT
        o.order_id,
        o.order_purchase_timestamp::date                                        AS purchase_date,
        o.customer_id,
        o.order_status,
        COALESCE(i.items_count, 0)                                              AS items_count,
        COALESCE(i.items_price_brl, 0)                                          AS items_price_brl,
        COALESCE(i.items_freight_brl, 0)                                        AS items_freight_brl,
        COALESCE(i.items_total_brl, 0)                                          AS items_total_brl,
        COALESCE(p.total_payment_brl, 0)                                        AS total_payment_brl,
        -- Conversión a USD al tipo de cambio PTAX del día de compra
        dd.fx_brl_per_usd,
        ROUND((COALESCE(i.items_price_brl, 0) / dd.fx_brl_per_usd)::numeric, 2) AS items_price_usd,
        ROUND((COALESCE(p.total_payment_brl, 0) / dd.fx_brl_per_usd)::numeric, 2) AS total_payment_usd,
        COALESCE(p.payment_rows_count, 0)                                       AS payment_rows_count,
        COALESCE(p.max_installments, 0)                                         AS max_installments,
        COALESCE(pp.primary_payment_type, 'unknown')                            AS primary_payment_type,
        r.review_score,
        CASE
            WHEN o.order_delivered_customer_date IS NOT NULL THEN
                ROUND((EXTRACT(EPOCH FROM (o.order_delivered_customer_date - o.order_purchase_timestamp)) / 86400.0)::numeric, 2)
            ELSE NULL
        END AS delivery_days,
        ROUND((EXTRACT(EPOCH FROM (o.order_estimated_delivery_date - o.order_purchase_timestamp)) / 86400.0)::numeric, 2) AS estimated_days,
        CASE
            WHEN o.order_delivered_customer_date IS NOT NULL THEN
                ROUND((EXTRACT(EPOCH FROM (o.order_delivered_customer_date - o.order_estimated_delivery_date)) / 86400.0)::numeric, 2)
            ELSE NULL
        END AS delay_days,
        CASE
            WHEN o.order_delivered_customer_date IS NULL THEN NULL
            WHEN o.order_delivered_customer_date > o.order_estimated_delivery_date THEN TRUE
            ELSE FALSE
        END AS is_late_delivery
    FROM public.orders o
    JOIN olist_olap.dim_date  dd ON o.order_purchase_timestamp::date = dd.date_key
    LEFT JOIN items_agg       i  ON o.order_id = i.order_id
    LEFT JOIN payments_agg    p  ON o.order_id = p.order_id
    LEFT JOIN primary_payment pp ON o.order_id = pp.order_id
    LEFT JOIN reviews_dedup   r  ON o.order_id = r.order_id
)
SELECT
    base.*,
    CASE
        WHEN delivery_days IS NULL THEN 'Sin entrega'
        WHEN delivery_days <= 5    THEN '0-5 días'
        WHEN delivery_days <= 10   THEN '6-10 días'
        WHEN delivery_days <= 20   THEN '11-20 días'
        WHEN delivery_days <= 30   THEN '21-30 días'
        ELSE '+30 días'
    END AS delivery_time_bucket
FROM base;

ALTER TABLE olist_olap.fact_orders ADD PRIMARY KEY (order_id);
ALTER TABLE olist_olap.fact_orders ADD CONSTRAINT fk_fact_orders_date     FOREIGN KEY (purchase_date) REFERENCES olist_olap.dim_date(date_key);
ALTER TABLE olist_olap.fact_orders ADD CONSTRAINT fk_fact_orders_customer FOREIGN KEY (customer_id)   REFERENCES olist_olap.dim_customer(customer_id);

CREATE INDEX idx_fact_orders_purchase_date ON olist_olap.fact_orders (purchase_date);
CREATE INDEX idx_fact_orders_customer_id   ON olist_olap.fact_orders (customer_id);
CREATE INDEX idx_fact_orders_status        ON olist_olap.fact_orders (order_status);
CREATE INDEX idx_fact_orders_payment_type  ON olist_olap.fact_orders (primary_payment_type);

-- Actualizamos estadísticas para que las consultas de Metabase sean rápidas
ANALYZE olist_olap.dim_date;
ANALYZE olist_olap.dim_product;
ANALYZE olist_olap.dim_customer;
ANALYZE olist_olap.dim_seller;
ANALYZE olist_olap.fact_sales;
ANALYZE olist_olap.fact_orders;

-- =============================================================================
-- 3. VALIDACIÓN AUTOMÁTICA OLTP vs. OLAP + COBERTURA FX (BRL -> USD)
-- =============================================================================
SELECT
    (SELECT COUNT(*)               FROM public.order_items)     AS oltp_items,
    (SELECT COUNT(*)               FROM olist_olap.fact_sales)  AS olap_fact_sales,
    (SELECT COUNT(*)               FROM public.orders)          AS oltp_orders,
    (SELECT COUNT(*)               FROM olist_olap.fact_orders) AS olap_fact_orders,
    (SELECT SUM(price)             FROM public.order_items)     AS oltp_price_brl,
    (SELECT SUM(price_brl)         FROM olist_olap.fact_sales)  AS olap_price_brl,
    (SELECT SUM(price_usd)         FROM olist_olap.fact_sales)  AS olap_price_usd,
    (SELECT COUNT(*)               FROM olist_olap.dim_date   WHERE fx_brl_per_usd IS NULL) AS null_fx_dates,
    (SELECT COUNT(*)               FROM olist_olap.fact_sales WHERE price_usd IS NULL)      AS null_price_usd;
