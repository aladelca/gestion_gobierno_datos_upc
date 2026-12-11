-- Silver: erp_loc_a101 (país de cada cliente, ERP)
-- Reglas:
--   * cid: 'AW-00011000' -> 'AW00011000' para enlazar con crm_cust_info.cst_key.
--   * cntry: 'DE' -> 'Germany'; 'US'/'USA' -> 'United States'; vacío -> 'n/a'.
SELECT
    REPLACE(cid, '-', '')                                  AS cid,
    CASE WHEN UPPER(cntry) = 'DE' THEN 'Germany'
         WHEN UPPER(cntry) IN ('US', 'USA') THEN 'United States'
         WHEN cntry IS NULL THEN 'n/a'
         ELSE cntry END                                    AS cntry,
    _ingest_date,
    _source_file
FROM erp_loc_a101
