-- Silver: erp_cust_az12 (datos demográficos de clientes del ERP)
-- Reglas:
--   * cid: 11 042 claves llevan prefijo 'NAS' ('NASAW00011000'); se quita para
--     que coincida con crm_cust_info.cst_key ('AW00011000').
--   * bdate: fechas futuras (16 filas, hasta 9999-11-20) -> NULL.
--   * gen: 'F'/'Female' -> 'Female', 'M'/'Male' -> 'Male', resto -> 'n/a'.
SELECT
    CASE WHEN cid LIKE 'NAS%' THEN SUBSTRING(cid, 4) ELSE cid END   AS cid,
    CASE WHEN CAST(bdate AS DATE) > CURRENT_DATE() THEN NULL
         ELSE CAST(bdate AS DATE) END                               AS bdate,
    CASE WHEN UPPER(gen) IN ('F', 'FEMALE') THEN 'Female'
         WHEN UPPER(gen) IN ('M', 'MALE') THEN 'Male'
         ELSE 'n/a' END                                             AS gen,
    _ingest_date,
    _source_file
FROM erp_cust_az12
