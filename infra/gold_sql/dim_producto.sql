WITH versiones AS (
    SELECT p.*, ROW_NUMBER() OVER (
        PARTITION BY prd_key ORDER BY prd_start_dt DESC NULLS LAST, prd_id DESC
    ) AS rn
    FROM crm_prd_info p
    WHERE prd_key IS NOT NULL
), claves AS (
    SELECT prd_key AS codigo_producto FROM versiones
    UNION
    SELECT sls_prd_key FROM crm_sales_details
)
SELECT
    k.codigo_producto,
    COALESCE(p.prd_nm, 'n/a') AS producto,
    COALESCE(p.prd_line, 'n/a') AS linea,
    COALESCE(c.cat, 'n/a') AS categoria,
    COALESCE(c.subcat, 'n/a') AS subcategoria,
    p.prd_cost AS costo_actual
FROM claves k
LEFT JOIN versiones p ON k.codigo_producto = p.prd_key AND p.rn = 1
LEFT JOIN erp_px_cat_g1v2 c ON p.cat_id = c.id
