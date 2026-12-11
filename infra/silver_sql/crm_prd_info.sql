-- Silver: crm_prd_info (productos del CRM, con historial de versiones)
-- Reglas:
--   * prd_key mezcla categoría y producto ('CO-RF-FR-R92B-58'):
--       cat_id  = 5 primeros caracteres con '-' -> '_'   ('CO_RF', enlaza con erp_px_cat_g1v2.id)
--       prd_key = desde el carácter 7                  ('FR-R92B-58', enlaza con crm_sales_details.sls_prd_key)
--   * prd_line: códigos a valores legibles; desconocido -> 'n/a'.
--   * prd_end_dt de origen no es fiable (200 filas terminan antes de empezar):
--     se recalcula como el día anterior al inicio de la siguiente versión del
--     mismo producto; la versión vigente queda con prd_end_dt NULL.
--   * Primero se deduplica por prd_id (última carga) para que la ventana LEAD
--     no vea la misma versión repetida si bronze tiene varias cargas.
WITH ultima_carga AS (
    SELECT
        *,
        ROW_NUMBER() OVER (PARTITION BY prd_id ORDER BY _ingest_date DESC, _source_file DESC) AS rn
    FROM crm_prd_info
    WHERE prd_id IS NOT NULL
)
SELECT
    CAST(prd_id AS INT)                                        AS prd_id,
    REPLACE(SUBSTRING(prd_key, 1, 5), '-', '_')                AS cat_id,
    SUBSTRING(prd_key, 7)                                      AS prd_key,
    prd_nm,
    CAST(prd_cost AS DECIMAL(12, 2))                           AS prd_cost,
    CASE UPPER(prd_line)
        WHEN 'M' THEN 'Mountain'
        WHEN 'R' THEN 'Road'
        WHEN 'S' THEN 'Other Sales'
        WHEN 'T' THEN 'Touring'
        ELSE 'n/a'
    END                                                        AS prd_line,
    CAST(prd_start_dt AS DATE)                                 AS prd_start_dt,
    DATE_SUB(
        LEAD(CAST(prd_start_dt AS DATE)) OVER (PARTITION BY prd_key ORDER BY CAST(prd_start_dt AS DATE)),
        1
    )                                                          AS prd_end_dt,
    _ingest_date,
    _source_file
FROM ultima_carga
WHERE rn = 1
