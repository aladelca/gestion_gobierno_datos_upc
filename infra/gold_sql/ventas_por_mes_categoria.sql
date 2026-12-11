-- Gold: ventas_por_mes_categoria
-- Grano: mes de pedido x categoría x subcategoría.
-- Las líneas sin fecha de pedido válida (19 de 60 398 en la carga inicial) se
-- excluyen: no se pueden asignar a un mes.
-- Cada producto (prd_key) pertenece a una única categoría en todas sus
-- versiones, por eso basta un DISTINCT para no duplicar ventas al unir.
WITH productos AS (
    SELECT DISTINCT prd_key, cat_id
    FROM crm_prd_info
)
SELECT
    CAST(DATE_TRUNC('MONTH', s.sls_order_dt) AS DATE)            AS mes,
    COALESCE(c.cat, 'n/a')                                      AS categoria,
    COALESCE(c.subcat, 'n/a')                                   AS subcategoria,
    COUNT(DISTINCT s.sls_ord_num)                               AS num_pedidos,
    COUNT(DISTINCT s.sls_cust_id)                               AS clientes_unicos,
    SUM(s.sls_quantity)                                         AS unidades,
    CAST(SUM(s.sls_sales) AS DECIMAL(14, 2))                    AS ventas_total,
    CAST(SUM(s.sls_sales) / COUNT(DISTINCT s.sls_ord_num) AS DECIMAL(14, 2)) AS ticket_medio
FROM crm_sales_details s
LEFT JOIN productos p
    ON s.sls_prd_key = p.prd_key
LEFT JOIN erp_px_cat_g1v2 c
    ON p.cat_id = c.id
WHERE s.sls_order_dt IS NOT NULL
GROUP BY
    CAST(DATE_TRUNC('MONTH', s.sls_order_dt) AS DATE),
    COALESCE(c.cat, 'n/a'),
    COALESCE(c.subcat, 'n/a')
