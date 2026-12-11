-- =============================================================================
-- 01_create_oltp_schema.sql
-- Crea las 9 tablas transaccionales normalizadas (OLTP) de Olist en `public`.
-- =============================================================================

-- Limpieza previa en orden inverso (hijos -> padres) para poder re-ejecutar
DROP TABLE IF EXISTS public.order_reviews CASCADE;
DROP TABLE IF EXISTS public.order_payments CASCADE;
DROP TABLE IF EXISTS public.order_items CASCADE;
DROP TABLE IF EXISTS public.orders CASCADE;
DROP TABLE IF EXISTS public.products CASCADE;
DROP TABLE IF EXISTS public.sellers CASCADE;
DROP TABLE IF EXISTS public.customers CASCADE;
DROP TABLE IF EXISTS public.geolocation CASCADE;
DROP TABLE IF EXISTS public.product_category_name_translation CASCADE;

-- 1. Traducción de categorías (portugués -> inglés)
CREATE TABLE public.product_category_name_translation (
    product_category_name         VARCHAR(100) PRIMARY KEY,
    product_category_name_english VARCHAR(100) NOT NULL
);

-- 2. Geolocalización (sin PK porque un código postal tiene muchas coordenadas)
CREATE TABLE public.geolocation (
    geolocation_zip_code_prefix VARCHAR(10)      NOT NULL,
    geolocation_lat             DOUBLE PRECISION NOT NULL,
    geolocation_lng             DOUBLE PRECISION NOT NULL,
    geolocation_city            VARCHAR(100)     NOT NULL,
    geolocation_state           CHAR(2)          NOT NULL
);

-- 3. Clientes
-- customer_id es único por pedido; customer_unique_id identifica a la persona real
CREATE TABLE public.customers (
    customer_id              VARCHAR(50)  PRIMARY KEY,
    customer_unique_id       VARCHAR(50)  NOT NULL,
    customer_zip_code_prefix VARCHAR(10)  NOT NULL,
    customer_city            VARCHAR(100) NOT NULL,
    customer_state           CHAR(2)      NOT NULL
);

-- 4. Vendedores
CREATE TABLE public.sellers (
    seller_id              VARCHAR(50)  PRIMARY KEY,
    seller_zip_code_prefix VARCHAR(10)  NOT NULL,
    seller_city            VARCHAR(100) NOT NULL,
    seller_state           CHAR(2)      NOT NULL
);

-- 5. Productos
-- Se conservan los nombres originales del CSV (incluidos 'lenght').
-- Sin FK a translation porque hay 610 NULLs y 2 categorías sin traducción oficial.
CREATE TABLE public.products (
    product_id                 VARCHAR(50)  PRIMARY KEY,
    product_category_name      VARCHAR(100),
    product_name_lenght        INTEGER,
    product_description_lenght INTEGER,
    product_photos_qty         INTEGER,
    product_weight_g           INTEGER,
    product_length_cm          INTEGER,
    product_height_cm          INTEGER,
    product_width_cm           INTEGER
);

-- 6. Pedidos (cabecera de la orden)
CREATE TABLE public.orders (
    order_id                      VARCHAR(50) PRIMARY KEY,
    customer_id                   VARCHAR(50) NOT NULL REFERENCES public.customers(customer_id),
    order_status                  VARCHAR(20) NOT NULL,
    order_purchase_timestamp      TIMESTAMP   NOT NULL,
    order_approved_at             TIMESTAMP,
    order_delivered_carrier_date  TIMESTAMP,
    order_delivered_customer_date TIMESTAMP,
    order_estimated_delivery_date TIMESTAMP   NOT NULL
);

-- 7. Ítems de pedido
-- Resuelve las relaciones N:N entre orders<->products y orders<->sellers
CREATE TABLE public.order_items (
    order_id            VARCHAR(50)    NOT NULL REFERENCES public.orders(order_id),
    order_item_id       INTEGER        NOT NULL,
    product_id          VARCHAR(50)    NOT NULL REFERENCES public.products(product_id),
    seller_id           VARCHAR(50)    NOT NULL REFERENCES public.sellers(seller_id),
    shipping_limit_date TIMESTAMP      NOT NULL,
    price               NUMERIC(10, 2) NOT NULL,
    freight_value       NUMERIC(10, 2) NOT NULL,
    PRIMARY KEY (order_id, order_item_id)
);

-- 8. Pagos por pedido (una orden puede tener múltiples medios/vouchers)
CREATE TABLE public.order_payments (
    order_id             VARCHAR(50)    NOT NULL REFERENCES public.orders(order_id),
    payment_sequential   INTEGER        NOT NULL,
    payment_type         VARCHAR(30)    NOT NULL,
    payment_installments INTEGER        NOT NULL,
    payment_value        NUMERIC(10, 2) NOT NULL,
    PRIMARY KEY (order_id, payment_sequential)
);

-- 9. Reseñas de pedidos
-- PK compuesta (review_id, order_id) porque 814 review_id se repiten en distintas órdenes
CREATE TABLE public.order_reviews (
    review_id               VARCHAR(50) NOT NULL,
    order_id                VARCHAR(50) NOT NULL REFERENCES public.orders(order_id),
    review_score            SMALLINT    NOT NULL,
    review_comment_title    TEXT,
    review_comment_message  TEXT,
    review_creation_date    TIMESTAMP   NOT NULL,
    review_answer_timestamp TIMESTAMP,
    PRIMARY KEY (review_id, order_id)
);
