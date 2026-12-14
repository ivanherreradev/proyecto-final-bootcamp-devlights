-- =============================================================================
-- 05_dashboard_queries.sql
-- Consultas SQL de cada gráfico del dashboard de Metabase.
-- Todas leen SOLO el esquema analítico `olist_olap` (nunca el OLTP).
--
-- Reglas comunes (una métrica = una sola fórmula):
--   * Ventas       = SUM(price_brl) / SUM(price_usd) de fact_sales
--                    (precio de los productos, sin flete).
--   * Pedido válido = order_status = 'delivered' (los cancelados no son venta).
--   * Pagos, cuotas, entregas y reviews por pedido salen de fact_orders
--     (1 fila por pedido -> sin fan-out).
--
-- Cómo usar: en Metabase -> + Nuevo -> Consulta SQL -> base "Olist Analytics"
-- -> pegar la consulta -> elegir la visualización indicada -> Guardar.
--
-- Gráficos usados en el dashboard final (3 pestañas):
--   Resumen ................. 1.1, 1.2, 1.3, 1.4, 1.7, 1.8
--   Productos y mercados .... 2.1, 3.1 (mapa con GeoJSON de estados de Brasil)
--   Logística y satisfacción  1.5, 3.2, 3.3
-- El resto de las consultas quedan como análisis complementarios.
-- =============================================================================


-- #############################################################################
-- PESTAÑA 1 · RESUMEN EJECUTIVO (BRL vs. USD)
-- Pregunta: ¿cuánto vendimos y cómo evolucionó el negocio frente a la devaluación?
-- #############################################################################

-- 1.1 Ventas totales USD · Visualización: Número (prefijo "US$ ")
SELECT ROUND(SUM(price_usd), 2) AS ventas_usd
FROM olist_olap.fact_sales
WHERE order_status = 'delivered';

-- 1.2 Ventas totales BRL · Visualización: Número (prefijo "R$ ")
SELECT ROUND(SUM(price_brl), 2) AS ventas_brl
FROM olist_olap.fact_sales
WHERE order_status = 'delivered';

-- 1.3 Pedidos entregados · Visualización: Número
SELECT COUNT(*) AS pedidos_entregados
FROM olist_olap.fact_orders
WHERE order_status = 'delivered';

-- 1.4 Ticket promedio USD · Visualización: Número (prefijo "US$ ")
SELECT ROUND(SUM(price_usd) / COUNT(DISTINCT order_id), 2) AS ticket_promedio_usd
FROM olist_olap.fact_sales
WHERE order_status = 'delivered';

-- 1.5 % de entregas a tiempo · Visualización: Número (sufijo " %")
SELECT ROUND(100.0 * AVG(CASE WHEN is_late_delivery THEN 0 ELSE 1 END), 1) AS pct_entregas_a_tiempo
FROM olist_olap.fact_orders
WHERE order_status = 'delivered'
  AND is_late_delivery IS NOT NULL;

-- 1.6 Review promedio · Visualización: Número (sufijo " ★")
SELECT ROUND(AVG(review_score), 2) AS review_promedio
FROM olist_olap.fact_orders
WHERE order_status = 'delivered';

-- 1.7 Ventas mensuales BRL vs. USD y cotización del dólar
--     Visualización: Combo (BRL y USD como barras o líneas, cotización como
--     línea en el eje derecho).
--     Se toma ene-2017 a ago-2018: los meses de 2016 y sep/oct-2018 tienen
--     muy pocos pedidos (inicio y corte del dataset) y distorsionan la serie.
SELECT
    DATE_TRUNC('month', f.purchase_date)::date AS mes,
    ROUND(SUM(f.price_brl), 2)                 AS ventas_brl,
    ROUND(SUM(f.price_usd), 2)                 AS ventas_usd,
    ROUND(AVG(d.fx_brl_per_usd), 4)            AS cotizacion_brl_por_usd
FROM olist_olap.fact_sales f
JOIN olist_olap.dim_date   d ON f.purchase_date = d.date_key
WHERE f.order_status = 'delivered'
  AND f.purchase_date BETWEEN '2017-01-01' AND '2018-08-31'
GROUP BY 1
ORDER BY 1;

-- 1.8 Pedidos por mes (estacionalidad, pico de Black Friday en nov-2017)
--     Visualización: Barras
SELECT
    DATE_TRUNC('month', purchase_date)::date AS mes,
    COUNT(*)                                 AS pedidos
FROM olist_olap.fact_orders
WHERE order_status = 'delivered'
  AND purchase_date BETWEEN '2017-01-01' AND '2018-08-31'
GROUP BY 1
ORDER BY 1;

-- 1.9 Ventas promedio por mes según estación del año (Brasil, hemisferio sur)
--     Visualización: Barras
--     Se usa el PROMEDIO MENSUAL (no la suma) porque el dataset no cubre la
--     misma cantidad de meses de cada estación.
SELECT
    season_br                          AS estacion,
    ROUND(AVG(ventas_usd_mes), 2)      AS ventas_usd_promedio_mensual
FROM (
    SELECT
        d.season_br,
        d.year_month,
        SUM(f.price_usd) AS ventas_usd_mes
    FROM olist_olap.fact_sales f
    JOIN olist_olap.dim_date   d ON f.purchase_date = d.date_key
    WHERE f.order_status = 'delivered'
      AND f.purchase_date BETWEEN '2017-01-01' AND '2018-08-31'
    GROUP BY d.season_br, d.year_month
) t
GROUP BY season_br
ORDER BY CASE season_br WHEN 'Verano' THEN 1 WHEN 'Otoño' THEN 2
                        WHEN 'Invierno' THEN 3 ELSE 4 END;


-- #############################################################################
-- PESTAÑA 2 · PRODUCTOS, CATEGORÍAS Y EFECTO FX
-- Pregunta: ¿qué se vende más y cómo cambió el precio en dólares?
-- #############################################################################

-- 2.1 Top 10 categorías por ventas USD · Visualización: Barras horizontales (Fila)
SELECT
    p.category_en              AS categoria,
    ROUND(SUM(f.price_usd), 2) AS ventas_usd
FROM olist_olap.fact_sales  f
JOIN olist_olap.dim_product p ON f.product_id = p.product_id
WHERE f.order_status = 'delivered'
GROUP BY p.category_en
ORDER BY ventas_usd DESC
LIMIT 10;

-- 2.2 Top 10 productos más vendidos (unidades) · Visualización: Barras horizontales
--     Olist no publica el nombre del producto: se muestra el inicio del ID + categoría.
SELECT
    LEFT(f.product_id, 8) || ' (' || p.category_en || ')' AS producto,
    COUNT(*)                                              AS unidades_vendidas,
    ROUND(SUM(f.price_usd), 2)                            AS ventas_usd
FROM olist_olap.fact_sales  f
JOIN olist_olap.dim_product p ON f.product_id = p.product_id
WHERE f.order_status = 'delivered'
GROUP BY f.product_id, p.category_en
ORDER BY unidades_vendidas DESC
LIMIT 10;

-- 2.3 Top 5 categorías según estación del año
--     Visualización: Barras agrupadas (eje X: estación, series: categoría)
WITH top5 AS (
    SELECT p.category_en
    FROM olist_olap.fact_sales  f
    JOIN olist_olap.dim_product p ON f.product_id = p.product_id
    WHERE f.order_status = 'delivered'
    GROUP BY p.category_en
    ORDER BY SUM(f.price_usd) DESC
    LIMIT 5
)
SELECT
    d.season_br                AS estacion,
    p.category_en              AS categoria,
    ROUND(SUM(f.price_usd), 2) AS ventas_usd
FROM olist_olap.fact_sales  f
JOIN olist_olap.dim_product p ON f.product_id   = p.product_id
JOIN olist_olap.dim_date    d ON f.purchase_date = d.date_key
WHERE f.order_status = 'delivered'
  AND p.category_en IN (SELECT category_en FROM top5)
GROUP BY d.season_br, p.category_en
ORDER BY CASE d.season_br WHEN 'Verano' THEN 1 WHEN 'Otoño' THEN 2
                          WHEN 'Invierno' THEN 3 ELSE 4 END,
         ventas_usd DESC;

-- 2.4 Precio promedio por producto: BRL vs. USD por mes (efecto devaluación)
--     Visualización: Líneas (USD en el eje derecho)
SELECT
    DATE_TRUNC('month', purchase_date)::date AS mes,
    ROUND(AVG(price_brl), 2)                 AS precio_promedio_brl,
    ROUND(AVG(price_usd), 2)                 AS precio_promedio_usd
FROM olist_olap.fact_sales
WHERE order_status = 'delivered'
  AND purchase_date BETWEEN '2017-01-01' AND '2018-08-31'
GROUP BY 1
ORDER BY 1;

-- 2.5 Precio promedio USD vs. peso del flete (%) por categoría
--     Visualización: Dispersión (X: precio, Y: flete %, tamaño: unidades)
--     Solo categorías con al menos 200 ítems para que el promedio sea confiable.
SELECT
    p.category_en                    AS categoria,
    ROUND(AVG(f.price_usd), 2)       AS precio_promedio_usd,
    ROUND(AVG(f.freight_pct), 2)     AS flete_pct_promedio,
    COUNT(*)                         AS unidades
FROM olist_olap.fact_sales  f
JOIN olist_olap.dim_product p ON f.product_id = p.product_id
WHERE f.order_status = 'delivered'
GROUP BY p.category_en
HAVING COUNT(*) >= 200
ORDER BY unidades DESC;


-- #############################################################################
-- PESTAÑA 3 · LOGÍSTICA Y SATISFACCIÓN DEL CLIENTE
-- Pregunta: ¿dónde vendemos y cómo afectan los retrasos a la calificación?
-- #############################################################################

-- 3.1 Ventas USD por estado (UF) del cliente
--     Visualización: Mapa de región (con el mapa personalizado de Brasil) o
--     Barras si no se configura el mapa.
SELECT
    c.state                    AS estado,
    ROUND(SUM(f.price_usd), 2) AS ventas_usd
FROM olist_olap.fact_sales   f
JOIN olist_olap.dim_customer c ON f.customer_id = c.customer_id
WHERE f.order_status = 'delivered'
GROUP BY c.state
ORDER BY ventas_usd DESC;

-- 3.2 Días promedio de entrega por estado · Visualización: Barras (o Mapa)
SELECT
    c.state                        AS estado,
    ROUND(AVG(o.delivery_days), 1) AS dias_promedio_entrega
FROM olist_olap.fact_orders  o
JOIN olist_olap.dim_customer c ON o.customer_id = c.customer_id
WHERE o.order_status = 'delivered'
  AND o.delivery_days IS NOT NULL
GROUP BY c.state
ORDER BY dias_promedio_entrega DESC;

-- 3.3 Review promedio: entregas a tiempo vs. atrasadas
--     Visualización: Barras. Una columna por grupo para poder darle un color a
--     cada barra (verde = a tiempo, rojo = atrasado), sufijo " ★", valores
--     visibles y eje Y de 0 a 5.
SELECT
    'Review promedio' AS grupo,
    ROUND(AVG(CASE WHEN NOT is_late_delivery THEN review_score END), 2) AS a_tiempo,
    ROUND(AVG(CASE WHEN is_late_delivery     THEN review_score END), 2) AS atrasado
FROM olist_olap.fact_orders
WHERE order_status = 'delivered'
  AND is_late_delivery IS NOT NULL
  AND review_score IS NOT NULL;

-- 3.4 Review promedio según tiempo de entrega · Visualización: Barras
SELECT
    delivery_time_bucket        AS tiempo_entrega,
    ROUND(AVG(review_score), 2) AS review_promedio,
    COUNT(*)                    AS pedidos
FROM olist_olap.fact_orders
WHERE order_status = 'delivered'
  AND delivery_days IS NOT NULL
  AND review_score IS NOT NULL
GROUP BY delivery_time_bucket
ORDER BY CASE delivery_time_bucket
             WHEN '0-5 días'   THEN 1 WHEN '6-10 días'  THEN 2
             WHEN '11-20 días' THEN 3 WHEN '21-30 días' THEN 4 ELSE 5 END;

-- 3.5 Distancia vendedor-cliente vs. flete y demora
--     Visualización: Combo (barras: flete USD promedio, línea: días de entrega)
SELECT
    CASE
        WHEN distance_km < 100  THEN '1. < 100 km'
        WHEN distance_km < 500  THEN '2. 100-500 km'
        WHEN distance_km < 1000 THEN '3. 500-1000 km'
        WHEN distance_km < 2000 THEN '4. 1000-2000 km'
        ELSE                         '5. > 2000 km'
    END                            AS rango_distancia,
    ROUND(AVG(freight_usd), 2)     AS flete_promedio_usd,
    ROUND(AVG(delivery_days), 1)   AS dias_promedio_entrega,
    COUNT(*)                       AS items
FROM olist_olap.fact_sales
WHERE order_status = 'delivered'
  AND distance_km IS NOT NULL
GROUP BY 1
ORDER BY 1;


-- #############################################################################
-- PESTAÑA 4 · CLIENTES, PAGOS Y VENDEDORES
-- Pregunta: ¿cómo pagan los clientes y quiénes venden más?
-- #############################################################################

-- 4.1 Medios de pago (pedidos según medio principal) · Visualización: Dona
SELECT
    primary_payment_type AS medio_de_pago,
    COUNT(*)             AS pedidos
FROM olist_olap.fact_orders
WHERE order_status = 'delivered'
  AND primary_payment_type <> 'unknown'
GROUP BY primary_payment_type
ORDER BY pedidos DESC;

-- 4.2 Ticket promedio USD según cantidad de cuotas · Visualización: Barras
SELECT
    CASE WHEN max_installments >= 10 THEN '10+' ELSE LPAD(max_installments::text, 2, '0') END AS cuotas,
    ROUND(AVG(items_price_usd), 2) AS ticket_promedio_usd,
    COUNT(*)                       AS pedidos
FROM olist_olap.fact_orders
WHERE order_status = 'delivered'
  AND max_installments >= 1
GROUP BY 1
ORDER BY 1;

-- 4.3 Top 10 vendedores por ventas USD · Visualización: Barras horizontales
--     Olist anonimiza a los vendedores: se muestra el inicio del ID + ciudad/estado.
SELECT
    LEFT(f.seller_id, 8) || ' (' || s.city || ' - ' || s.state || ')' AS vendedor,
    ROUND(SUM(f.price_usd), 2)                                        AS ventas_usd
FROM olist_olap.fact_sales f
JOIN olist_olap.dim_seller s ON f.seller_id = s.seller_id
WHERE f.order_status = 'delivered'
GROUP BY f.seller_id, s.city, s.state
ORDER BY ventas_usd DESC
LIMIT 10;

-- 4.4 Vendedores: días promedio de entrega vs. review promedio
--     Visualización: Dispersión (X: días, Y: review, tamaño: pedidos)
--     Se toman los ítems de cada vendedor agrupados por pedido para no contar
--     dos veces la review de un pedido con varios ítems del mismo vendedor.
--     Solo vendedores con al menos 50 pedidos.
WITH por_pedido AS (
    SELECT DISTINCT seller_id, order_id, delivery_days, review_score
    FROM olist_olap.fact_sales
    WHERE order_status = 'delivered'
      AND delivery_days IS NOT NULL
      AND review_score IS NOT NULL
)
SELECT
    LEFT(seller_id, 8)             AS vendedor,
    ROUND(AVG(delivery_days), 1)   AS dias_promedio_entrega,
    ROUND(AVG(review_score), 2)    AS review_promedio,
    COUNT(*)                       AS pedidos
FROM por_pedido
GROUP BY seller_id
HAVING COUNT(*) >= 50
ORDER BY pedidos DESC;

-- 4.5 Tasa de recompra (clientes reales con más de 1 pedido)
--     Visualización: Número (sufijo " %")
--     Se usa customer_unique_id: customer_id cambia en cada pedido.
SELECT ROUND(100.0 * AVG(CASE WHEN pedidos > 1 THEN 1 ELSE 0 END), 2) AS tasa_recompra_pct
FROM (
    SELECT c.customer_unique_id, COUNT(*) AS pedidos
    FROM olist_olap.fact_orders  o
    JOIN olist_olap.dim_customer c ON o.customer_id = c.customer_id
    WHERE o.order_status = 'delivered'
    GROUP BY c.customer_unique_id
) t;
