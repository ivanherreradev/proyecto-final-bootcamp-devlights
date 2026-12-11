-- =============================================================================
-- 02b_load_fx_rates.sql
-- Crea y carga la tabla de cotizaciones históricas oficiales BRL/USD (PTAX)
-- obtenidas desde la API del Banco Central de Brasil en `public`.
-- =============================================================================

DROP TABLE IF EXISTS public.exchange_rates_brl_usd CASCADE;

CREATE TABLE public.exchange_rates_brl_usd (
    rate_date       DATE           PRIMARY KEY,
    buy_rate        NUMERIC(10, 4) NOT NULL,
    sell_rate       NUMERIC(10, 4) NOT NULL,
    quote_timestamp TIMESTAMP      NOT NULL,
    source          VARCHAR(30)    NOT NULL
);

COPY public.exchange_rates_brl_usd
FROM '/tmp/olist_fx/bcb_ptax.csv'
WITH (FORMAT csv, HEADER true, ENCODING 'UTF8');

-- Verificación rápida de la serie cargada
SELECT
    COUNT(*)         AS dias_habiles_cargados,
    MIN(rate_date)   AS primera_fecha,
    MAX(rate_date)   AS ultima_fecha,
    MIN(sell_rate)   AS min_brl_por_usd,
    MAX(sell_rate)   AS max_brl_por_usd
FROM public.exchange_rates_brl_usd;
