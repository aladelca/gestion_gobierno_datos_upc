-- Ejecutar en retail_dw_gold. Cada resultado cuenta incidencias y debe valer 0.
WITH grano AS (
    SELECT numero_pedido, codigo_producto
    FROM fact_ventas
    GROUP BY numero_pedido, codigo_producto
    HAVING COUNT(*) > 1
), diferencias AS (
    SELECT COUNT(*) AS incidencias
    FROM fact_ventas v
    FULL JOIN retail_dw_silver.crm_sales_details s
        ON v.numero_pedido = s.sls_ord_num AND v.codigo_producto = s.sls_prd_key
    WHERE v.numero_pedido IS NULL OR s.sls_ord_num IS NULL
       OR v.cantidad IS DISTINCT FROM s.sls_quantity
       OR v.importe_venta IS DISTINCT FROM s.sls_sales
       OR v.precio_unitario IS DISTINCT FROM s.sls_price
       OR v.cliente_id IS DISTINCT FROM COALESCE(s.sls_cust_id, 0)
       OR v.fecha_pedido_id IS DISTINCT FROM COALESCE(CAST(DATE_FORMAT(s.sls_order_dt, '%Y%m%d') AS INTEGER), 0)
       OR v.fecha_envio_id IS DISTINCT FROM COALESCE(CAST(DATE_FORMAT(s.sls_ship_dt, '%Y%m%d') AS INTEGER), 0)
       OR v.fecha_vencimiento_id IS DISTINCT FROM COALESCE(CAST(DATE_FORMAT(s.sls_due_dt, '%Y%m%d') AS INTEGER), 0)
), sin_dimension AS (
    SELECT COUNT(*) AS incidencias
    FROM fact_ventas v
    LEFT JOIN dim_cliente c ON c.cliente_id = v.cliente_id
    LEFT JOIN dim_producto p ON p.codigo_producto = v.codigo_producto
    LEFT JOIN dim_fecha pedido ON pedido.fecha_id = v.fecha_pedido_id
    LEFT JOIN dim_fecha envio ON envio.fecha_id = v.fecha_envio_id
    LEFT JOIN dim_fecha vence ON vence.fecha_id = v.fecha_vencimiento_id
    WHERE c.cliente_id IS NULL OR p.codigo_producto IS NULL
       OR pedido.fecha_id IS NULL OR envio.fecha_id IS NULL OR vence.fecha_id IS NULL
)
SELECT 'lineas_duplicadas' AS control, COUNT(*) AS incidencias FROM grano
UNION ALL SELECT 'diferencias_con_silver', incidencias FROM diferencias
UNION ALL SELECT 'lineas_sin_dimension', incidencias FROM sin_dimension
UNION ALL SELECT 'claves_cliente_invalidas', COUNT(*) - COUNT(DISTINCT cliente_id) FROM dim_cliente
UNION ALL SELECT 'claves_producto_invalidas', COUNT(*) - COUNT(DISTINCT codigo_producto) FROM dim_producto
UNION ALL SELECT 'claves_fecha_invalidas', COUNT(*) - COUNT(DISTINCT fecha_id) FROM dim_fecha
