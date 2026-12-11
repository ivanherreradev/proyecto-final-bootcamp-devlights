-- =============================================================================
-- 03_explore_oltp.sql
-- Exploración de la base transaccional Olist (schema `public`).
--
-- Objetivo:
--   Entender la estructura real, calidad de datos, relaciones y posibles
--   trampas del dataset ANTES de diseñar el modelo analítico (`dw`).
--   Cada consulta incluye: qué se consulta, qué resultados arroja y qué
--   decisión de modelado fundamenta.
-- =============================================================================


-- -----------------------------------------------------------------------------
-- 1. ESTADOS Y RANGO DE FECHAS DE LOS PEDIDOS (public.orders)
-- -----------------------------------------------------------------------------
-- Qué se consulta:
--   Cantidad de pedidos por estado y fechas mínima y máxima de compra.
--
-- Qué resultados arroja:
--   - Total: 99.441 pedidos entre 2016-09-04 y 2018-10-17.
--   - 96.478 son 'delivered' (~97%), con última entrega comprada el 2018-08-29.
--   - El resto son no entregados: 1.107 shipped, 625 canceled, 609 unavailable,
--     314 invoiced, 301 processing, 5 created y 2 approved.
--   - La última fecha del dataset (2018-10-17) corresponde a un pedido cancelado.
--
-- Conclusión / Decisión para el modelo analítico:
--   Conservar la columna `order_status` en las tablas de hechos y filtrar por
--   `order_status = 'delivered'` al reportar ventas efectivas en el dashboard.
-- -----------------------------------------------------------------------------
SELECT
    order_status,
    COUNT(*)                      AS cantidad_ordenes,
    MIN(order_purchase_timestamp) AS primera_compra,
    MAX(order_purchase_timestamp) AS ultima_compra
FROM public.orders
GROUP BY order_status
ORDER BY cantidad_ordenes DESC;


-- -----------------------------------------------------------------------------
-- 2A. ÍTEMS DE PEDIDO Y RELACIÓN N:N CON VENDEDORES (public.order_items)
-- -----------------------------------------------------------------------------
-- Qué se consulta:
--   Cuántos pedidos tienen ítems, cuántos ítems existen en total y ejemplos de
--   pedidos que contienen productos de más de un vendedor distinto.
--
-- Qué resultados arroja:
--   - 98.666 pedidos tienen ítems (775 pedidos de `orders`, mayormente cancelados
--     o no disponibles, no tienen ítems).
--   - 112.650 ítems en total (13.984 son ítems adicionales dentro de un pedido).
--   - Hay pedidos con múltiples vendedores distintos (ej. 00bcee89... tiene 4
--     ítems de 2 vendedores), confirmando relaciones N:N reales:
--     orders <-> products y orders <-> sellers.
--
-- Conclusión / Decisión para el modelo analítico:
--   La tabla principal de hechos de ventas (`fact_sales`) debe tener granularidad
--   de 1 fila por ítem vendido (order_id, order_item_id), con enlaces tanto a
--   `dim_product` como a `dim_seller`.
-- -----------------------------------------------------------------------------
SELECT
    COUNT(DISTINCT order_id)                  AS ordenes_con_items,
    COUNT(*)                                  AS total_items,
    COUNT(*) FILTER (WHERE order_item_id > 1) AS items_adicionales
FROM public.order_items;

SELECT
    order_id,
    COUNT(*)                  AS items,
    COUNT(DISTINCT seller_id) AS vendedores_distintos
FROM public.order_items
GROUP BY order_id
HAVING COUNT(DISTINCT seller_id) > 1
LIMIT 5;


-- -----------------------------------------------------------------------------
-- 2B. COMPROBACIÓN DEL FLETE POR ÍTEM VS. PAGO REAL (order_items vs order_payments)
-- -----------------------------------------------------------------------------
-- Qué se consulta:
--   Si la suma de (price + freight_value) por pedido coincide con el total pagado
--   en `order_payments`, para verificar si el flete está prorrateado por ítem o
--   repetido por pedido.
--
-- Qué resultados arroja:
--   - De 98.665 pedidos comparados, 98.405 coinciden exacto (tolerancia <= 0.05),
--     es decir un 99,74% de coincidencia.
--
-- Conclusión / Decisión para el modelo analítico:
--   A diferencia de Northwind (donde el flete era uno solo por pedido), en Olist
--   `freight_value` SÍ viene dividido por ítem. Por lo tanto, es correcto incluir
--   `price` y `freight_value` juntos en `fact_sales` sin duplicar fletes al sumar.
-- -----------------------------------------------------------------------------
WITH items_por_orden AS (
    SELECT
        order_id,
        SUM(price + freight_value) AS total_items
    FROM public.order_items
    GROUP BY order_id
),
pagos_por_orden AS (
    SELECT
        order_id,
        SUM(payment_value) AS total_pagado
    FROM public.order_payments
    GROUP BY order_id
)
SELECT
    COUNT(*) AS ordenes_comparadas,
    COUNT(*) FILTER (WHERE ABS(i.total_items - p.total_pagado) <= 0.05) AS coinciden_exacto,
    ROUND(
        100.0 * COUNT(*) FILTER (WHERE ABS(i.total_items - p.total_pagado) <= 0.05) / COUNT(*),
        2
    ) AS pct_coincidencia
FROM items_por_orden i
JOIN pagos_por_orden p ON i.order_id = p.order_id;


-- -----------------------------------------------------------------------------
-- 3A. DETECCIÓN DE ERROR DE DUPLICACIÓN / FAN-OUT (pagos y reseñas)
-- -----------------------------------------------------------------------------
-- Qué se consulta:
--   Cuántos pedidos tienen más de un pago o más de una reseña, y qué pasa con
--   la suma de ventas si se hace un JOIN directo entre order_items y order_payments.
--
-- Qué resultados arroja:
--   - 2.961 pedidos tienen múltiples medios de pago.
--   - 547 pedidos tienen múltiples reseñas.
--   - Suma real de ventas en order_items: 13.591.643,70 BRL.
--   - Suma al hacer JOIN directo con order_payments: 14.209.115,34 BRL
--     (+617.471,64 BRL inflados artificialmente por duplicación de filas).
--
-- Conclusión / Decisión para el modelo analítico:
--   NO mezclar `order_payments` ni `order_reviews` directamente con `order_items`.
--   Separar en dos tablas de hechos:
--     1) `fact_sales` (grano: 1 fila por ítem vendido).
--     2) `fact_orders` (grano: 1 fila por pedido, con pagos y reseñas agregados).
-- -----------------------------------------------------------------------------
SELECT
    (SELECT COUNT(*) FROM (SELECT order_id FROM public.order_payments GROUP BY order_id HAVING COUNT(*) > 1) t) AS ordenes_con_multiples_pagos,
    (SELECT COUNT(*) FROM (SELECT order_id FROM public.order_reviews  GROUP BY order_id HAVING COUNT(*) > 1) t) AS ordenes_con_multiples_reviews;

SELECT
    (SELECT SUM(price) FROM public.order_items) AS ventas_reales_brl,
    (SELECT SUM(oi.price)
     FROM public.order_items oi
     JOIN public.order_payments op ON oi.order_id = op.order_id) AS ventas_infladas_por_fanout_brl;


-- -----------------------------------------------------------------------------
-- 3B. EJEMPLO CONCRETO DE FAN-OUT EN UN PEDIDO REAL
-- -----------------------------------------------------------------------------
-- Qué se consulta:
--   Un pedido con 2 ítems y 2 pagos al unir ambas tablas directamente.
--
-- Qué resultados arroja:
--   - El pedido 03ecec245220b63fd7f68c1737ba99ba tiene 2 ítems (189.00 y 109.90)
--     y 2 pagos (credit_card 319.34 y voucher 56.39).
--   - El JOIN directo genera 2 x 2 = 4 filas, repitiendo cada precio y cada pago
--     dos veces.
--
-- Conclusión / Decisión para el modelo analítico:
--   Evidencia concreta para explicar en el informe por qué se respetan las
--   granularidades en tablas de hechos separadas.
-- -----------------------------------------------------------------------------
WITH ejemplo AS (
    SELECT oi.order_id
    FROM public.order_items oi
    JOIN public.order_payments op ON oi.order_id = op.order_id
    GROUP BY oi.order_id
    HAVING COUNT(DISTINCT oi.order_item_id) = 2
       AND COUNT(DISTINCT op.payment_sequential) = 2
    LIMIT 1
)
SELECT
    oi.order_id,
    oi.order_item_id,
    oi.price,
    op.payment_sequential,
    op.payment_type,
    op.payment_value
FROM public.order_items oi
JOIN public.order_payments op ON oi.order_id = op.order_id
WHERE oi.order_id = (SELECT order_id FROM ejemplo)
ORDER BY oi.order_item_id, op.payment_sequential;


-- -----------------------------------------------------------------------------
-- 4. CLIENTES POR PEDIDO VS. PERSONAS REALES (public.customers)
-- -----------------------------------------------------------------------------
-- Qué se consulta:
--   Diferencia entre cantidad de `customer_id` y cantidad de `customer_unique_id`.
--
-- Qué resultados arroja:
--   - 99.441 filas y 99.441 `customer_id` distintos (1 nuevo por cada pedido).
--   - Solo 96.096 `customer_unique_id` distintos (personas reales).
--   - La diferencia (3.345) corresponde a recompras de clientes existentes.
--
-- Conclusión / Decisión para el modelo analítico:
--   Incluir ambas columnas en `dim_customer`: `customer_id` como clave para
--   unir con los pedidos y `customer_unique_id` para contar clientes únicos y
--   medir la tasa de recompra real.
-- -----------------------------------------------------------------------------
SELECT
    COUNT(*)                           AS filas_customers,
    COUNT(DISTINCT customer_id)        AS customer_id_unicos,
    COUNT(DISTINCT customer_unique_id) AS personas_reales_unicas
FROM public.customers;


-- -----------------------------------------------------------------------------
-- 5. CALIDAD DE CATEGORÍAS Y TRADUCCIONES (products vs translation)
-- -----------------------------------------------------------------------------
-- Qué se consulta:
--   Productos que no encuentran coincidencia en la tabla de traducciones al inglés.
--
-- Qué resultados arroja:
--   - 610 productos tienen `product_category_name` en NULL.
--   - 10 productos son 'portateis_cozinha_e_preparadores_de_alimentos' y 3 son
--     'pc_gamer', categorías presentes en `products` pero ausentes en la tabla
--     de traducciones.
--
-- Conclusión / Decisión para el modelo analítico:
--   Construir `dim_product` usando LEFT JOIN (nunca INNER JOIN, para no perder
--   623 productos), asignar 'unknown' a los NULL y traducir manualmente las 2
--   categorías faltantes.
-- -----------------------------------------------------------------------------
SELECT
    COALESCE(p.product_category_name, '[NULL]') AS categoria_pt,
    t.product_category_name_english             AS categoria_en,
    COUNT(*)                                    AS cantidad_productos
FROM public.products p
LEFT JOIN public.product_category_name_translation t
       ON p.product_category_name = t.product_category_name
WHERE t.product_category_name_english IS NULL
GROUP BY p.product_category_name, t.product_category_name_english
ORDER BY cantidad_productos DESC;


-- -----------------------------------------------------------------------------
-- 6A. DUPLICADOS Y COORDENADAS FUERA DE BRASIL (public.geolocation)
-- -----------------------------------------------------------------------------
-- Qué se consulta:
--   Total de filas vs. códigos postales únicos, rango de coordenadas y cuántas
--   caen fuera del territorio de Brasil (lat -35 a 6, lng -75 a -32).
--
-- Qué resultados arroja:
--   - 1.000.163 filas para solo 19.015 códigos postales únicos (~52 filas por zip).
--   - 29 filas tienen coordenadas fuera de Brasil (hasta lat 45 y lng 121).
--
-- Conclusión / Decisión para el modelo analítico:
--   Deduplicar `geolocation` promediando lat/lng por código postal (GROUP BY)
--   filtrando previamente las 29 coordenadas atípicas, para obtener 1 fila limpia
--   por código postal y evitar explosión de filas al unir con clientes/vendedores.
-- -----------------------------------------------------------------------------
SELECT
    COUNT(*)                                    AS total_filas,
    COUNT(DISTINCT geolocation_zip_code_prefix) AS codigos_postales_unicos,
    MIN(geolocation_lat)                        AS min_lat,
    MAX(geolocation_lat)                        AS max_lat,
    MIN(geolocation_lng)                        AS min_lng,
    MAX(geolocation_lng)                        AS max_lng,
    COUNT(*) FILTER (
        WHERE geolocation_lat NOT BETWEEN -35 AND 6
           OR geolocation_lng NOT BETWEEN -75 AND -32
    ) AS coordenadas_fuera_de_brasil
FROM public.geolocation;


-- -----------------------------------------------------------------------------
-- 6B. VERIFICACIÓN: ¿SON ENVÍOS INTERNACIONALES O ERRORES DE GEOCODIFICACIÓN?
-- -----------------------------------------------------------------------------
-- Qué se consulta:
--   Detalle de las 29 filas fuera de Brasil, comparación con el resto de filas
--   de esos mismos códigos postales y listado de estados en customers y sellers.
--
-- Qué resultados arroja:
--   - Todas las filas corresponden a ciudades y estados de Brasil, pero con
--     coordenadas erróneas de ciudades homónimas en otros países (ej. Santa Rosa,
--     RS geocodificada en Santa Rosa, La Pampa, Argentina; Portela, RJ en España;
--     Santa Lucía, RS en Filipinas).
--   - Para los mismos códigos postales, la gran mayoría de las filas sí están
--     dentro de Brasil (ej. zip 98780: 136 filas en Brasil vs. 3 en Argentina).
--   - `customers` tiene exactamente los 27 estados brasileños (26 + DF) y
--     `sellers` tiene 23 estados brasileños: NO existen envíos internacionales.
--
-- Conclusión / Decisión para el modelo analítico:
--   Confirmado que las 29 filas son ruido de geocodificación y es seguro
--   excluirlas antes de calcular el promedio de coordenadas por código postal.
-- -----------------------------------------------------------------------------
SELECT
    geolocation_zip_code_prefix,
    geolocation_city,
    geolocation_state,
    ROUND(geolocation_lat::numeric, 4) AS lat,
    ROUND(geolocation_lng::numeric, 4) AS lng
FROM public.geolocation
WHERE geolocation_lat NOT BETWEEN -35 AND 6
   OR geolocation_lng NOT BETWEEN -75 AND -32
ORDER BY geolocation_lat DESC;

WITH zips_raros AS (
    SELECT DISTINCT geolocation_zip_code_prefix
    FROM public.geolocation
    WHERE geolocation_lat NOT BETWEEN -35 AND 6
       OR geolocation_lng NOT BETWEEN -75 AND -32
)
SELECT
    g.geolocation_zip_code_prefix,
    g.geolocation_city,
    g.geolocation_state,
    COUNT(*) AS total_filas_zip,
    COUNT(*) FILTER (
        WHERE g.geolocation_lat BETWEEN -35 AND 6
          AND g.geolocation_lng BETWEEN -75 AND -32
    ) AS dentro_brasil,
    COUNT(*) FILTER (
        WHERE g.geolocation_lat NOT BETWEEN -35 AND 6
           OR g.geolocation_lng NOT BETWEEN -75 AND -32
    ) AS fuera_brasil
FROM public.geolocation g
JOIN zips_raros z ON g.geolocation_zip_code_prefix = z.geolocation_zip_code_prefix
GROUP BY g.geolocation_zip_code_prefix, g.geolocation_city, g.geolocation_state
ORDER BY fuera_brasil DESC
LIMIT 10;

SELECT
    'customers' AS tabla,
    COUNT(DISTINCT customer_state) AS cant_estados,
    STRING_AGG(DISTINCT customer_state, ', ' ORDER BY customer_state) AS estados
FROM public.customers
UNION ALL
SELECT
    'sellers',
    COUNT(DISTINCT seller_state),
    STRING_AGG(DISTINCT seller_state, ', ' ORDER BY seller_state)
FROM public.sellers;
