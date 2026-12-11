-- Silver ya garantiza una fila por (sls_ord_num, sls_prd_key).
SELECT
    sls_ord_num AS numero_pedido,
    sls_prd_key AS codigo_producto,
    COALESCE(sls_cust_id, 0) AS cliente_id,
    COALESCE(CAST(DATE_FORMAT(sls_order_dt, 'yyyyMMdd') AS INT), 0) AS fecha_pedido_id,
    COALESCE(CAST(DATE_FORMAT(sls_ship_dt, 'yyyyMMdd') AS INT), 0) AS fecha_envio_id,
    COALESCE(CAST(DATE_FORMAT(sls_due_dt, 'yyyyMMdd') AS INT), 0) AS fecha_vencimiento_id,
    sls_quantity AS cantidad,
    sls_price AS precio_unitario,
    sls_sales AS importe_venta
FROM crm_sales_details
