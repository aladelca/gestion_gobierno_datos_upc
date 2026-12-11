-- Silver: crm_cust_info (clientes del CRM)
-- Entrada: vista crm_cust_info con limpieza genérica (snake_case, trim, vacíos -> NULL).
-- Reglas:
--   * Estado civil y género: códigos a valores legibles; desconocido -> 'n/a'.
--   * cst_create_date a DATE.
--   * Las 4 filas sin cst_id van a cuarentena y los 6 cst_id duplicados se
--     resuelven en el job (primary_keys + dedupe_order_by = cst_create_date).
SELECT
    CAST(cst_id AS INT)                    AS cst_id,
    cst_key,
    cst_firstname,
    cst_lastname,
    CASE UPPER(cst_marital_status)
        WHEN 'S' THEN 'Single'
        WHEN 'M' THEN 'Married'
        ELSE 'n/a'
    END                                    AS cst_marital_status,
    CASE UPPER(cst_gndr)
        WHEN 'F' THEN 'Female'
        WHEN 'M' THEN 'Male'
        ELSE 'n/a'
    END                                    AS cst_gndr,
    CAST(cst_create_date AS DATE)          AS cst_create_date,
    _ingest_date,
    _source_file
FROM crm_cust_info
