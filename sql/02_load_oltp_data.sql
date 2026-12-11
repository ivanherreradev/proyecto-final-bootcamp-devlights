-- =============================================================================
-- 02_load_oltp_data.sql
-- Carga masiva de los 9 CSVs desde /tmp/olist_data/ (orden padres -> hijos).
-- =============================================================================

COPY public.product_category_name_translation
FROM '/tmp/olist_data/product_category_name_translation.csv'
WITH (FORMAT csv, HEADER true, ENCODING 'UTF8');

COPY public.geolocation
FROM '/tmp/olist_data/olist_geolocation_dataset.csv'
WITH (FORMAT csv, HEADER true, ENCODING 'UTF8');

COPY public.customers
FROM '/tmp/olist_data/olist_customers_dataset.csv'
WITH (FORMAT csv, HEADER true, ENCODING 'UTF8');

COPY public.sellers
FROM '/tmp/olist_data/olist_sellers_dataset.csv'
WITH (FORMAT csv, HEADER true, ENCODING 'UTF8');

COPY public.products
FROM '/tmp/olist_data/olist_products_dataset.csv'
WITH (FORMAT csv, HEADER true, ENCODING 'UTF8');

COPY public.orders
FROM '/tmp/olist_data/olist_orders_dataset.csv'
WITH (FORMAT csv, HEADER true, ENCODING 'UTF8');

COPY public.order_items
FROM '/tmp/olist_data/olist_order_items_dataset.csv'
WITH (FORMAT csv, HEADER true, ENCODING 'UTF8');

COPY public.order_payments
FROM '/tmp/olist_data/olist_order_payments_dataset.csv'
WITH (FORMAT csv, HEADER true, ENCODING 'UTF8');

COPY public.order_reviews
FROM '/tmp/olist_data/olist_order_reviews_dataset.csv'
WITH (FORMAT csv, HEADER true, ENCODING 'UTF8');

-- Índice de apoyo para consultas y deduplicación posterior de geolocation
CREATE INDEX idx_geolocation_zip
    ON public.geolocation (geolocation_zip_code_prefix);

-- Verificación de conteo de filas cargadas
SELECT 'product_category_name_translation' AS tabla, COUNT(*) AS filas FROM public.product_category_name_translation
UNION ALL SELECT 'geolocation',    COUNT(*) FROM public.geolocation
UNION ALL SELECT 'customers',      COUNT(*) FROM public.customers
UNION ALL SELECT 'sellers',        COUNT(*) FROM public.sellers
UNION ALL SELECT 'products',       COUNT(*) FROM public.products
UNION ALL SELECT 'orders',         COUNT(*) FROM public.orders
UNION ALL SELECT 'order_items',    COUNT(*) FROM public.order_items
UNION ALL SELECT 'order_payments', COUNT(*) FROM public.order_payments
UNION ALL SELECT 'order_reviews',  COUNT(*) FROM public.order_reviews
ORDER BY tabla;
