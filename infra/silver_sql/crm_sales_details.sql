-- Silver: crm_sales_details (líneas de pedido del CRM)
-- Reglas:
--   * Fechas llegan como enteros YYYYMMDD; las inválidas (0, longitud != 8) -> NULL.
--   * Importes (DECIMAL 12,2):
--       sls_sales: si es NULL, <= 0 o distinto de cantidad * |precio| -> cantidad * |precio|
--       sls_price: si es NULL o <= 0 -> sls_sales / cantidad
WITH tipado AS (
    SELECT
        sls_ord_num,
        sls_prd_key,
        CAST(sls_cust_id AS INT)                                AS sls_cust_id,
        CAST(sls_order_dt AS STRING)                            AS order_dt_txt,
        CAST(sls_ship_dt AS STRING)                             AS ship_dt_txt,
        CAST(sls_due_dt AS STRING)                              AS due_dt_txt,
        CAST(sls_sales AS DECIMAL(12, 2))                       AS sales_origen,
        CAST(sls_quantity AS INT)                               AS sls_quantity,
        CAST(sls_price AS DECIMAL(12, 2))                       AS price_origen,
        _ingest_date,
        _source_file
    FROM crm_sales_details
)
SELECT
    sls_ord_num,
    sls_prd_key,
    sls_cust_id,
    CASE WHEN LENGTH(order_dt_txt) = 8 AND order_dt_txt <> '00000000'
         THEN TO_DATE(order_dt_txt, 'yyyyMMdd') END             AS sls_order_dt,
    CASE WHEN LENGTH(ship_dt_txt) = 8 AND ship_dt_txt <> '00000000'
         THEN TO_DATE(ship_dt_txt, 'yyyyMMdd') END              AS sls_ship_dt,
    CASE WHEN LENGTH(due_dt_txt) = 8 AND due_dt_txt <> '00000000'
         THEN TO_DATE(due_dt_txt, 'yyyyMMdd') END               AS sls_due_dt,
    CAST(
        CASE WHEN sales_origen IS NULL
                  OR sales_origen <= 0
                  OR sales_origen <> sls_quantity * ABS(price_origen)
             THEN sls_quantity * ABS(price_origen)
             ELSE sales_origen
        END AS DECIMAL(12, 2))                                  AS sls_sales,
    sls_quantity,
    CAST(
        CASE WHEN price_origen IS NULL OR price_origen <= 0
             THEN sales_origen / NULLIF(sls_quantity, 0)
             ELSE price_origen
        END AS DECIMAL(12, 2))                                  AS sls_price,
    _ingest_date,
    _source_file
FROM tipado
