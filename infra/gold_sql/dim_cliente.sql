-- Incluye también los clientes de ventas cuya ficha todavía no llegó al CRM.
WITH claves AS (
    SELECT cst_id AS cliente_id FROM crm_cust_info
    UNION
    SELECT COALESCE(sls_cust_id, 0) FROM crm_sales_details
)
SELECT
    k.cliente_id,
    c.cst_key AS codigo_cliente,
    c.cst_firstname AS nombre,
    c.cst_lastname AS apellido,
    COALESCE(c.cst_marital_status, 'n/a') AS estado_civil,
    COALESCE(NULLIF(c.cst_gndr, 'n/a'), e.gen, 'n/a') AS genero,
    e.bdate AS fecha_nacimiento,
    c.cst_create_date AS fecha_alta,
    COALESCE(l.cntry, 'n/a') AS pais
FROM claves k
LEFT JOIN crm_cust_info c ON k.cliente_id = c.cst_id
LEFT JOIN erp_cust_az12 e ON c.cst_key = e.cid
LEFT JOIN erp_loc_a101 l ON c.cst_key = l.cid
