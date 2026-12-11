WITH limites AS (
    SELECT
        MIN(LEAST(sls_order_dt, sls_ship_dt, sls_due_dt)) AS inicio,
        MAX(GREATEST(sls_order_dt, sls_ship_dt, sls_due_dt)) AS fin
    FROM crm_sales_details
), calendario AS (
    SELECT EXPLODE(SEQUENCE(inicio, fin, INTERVAL 1 DAY)) AS fecha
    FROM limites
)
SELECT
    CAST(DATE_FORMAT(fecha, 'yyyyMMdd') AS INT) AS fecha_id,
    fecha, YEAR(fecha) AS anio, QUARTER(fecha) AS trimestre,
    MONTH(fecha) AS mes, DAY(fecha) AS dia
FROM calendario
UNION ALL
SELECT 0, CAST(NULL AS DATE), NULL, NULL, NULL, NULL
