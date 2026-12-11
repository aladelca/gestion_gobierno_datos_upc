# Catálogo de datasets del lakehouse. Cada entrada crea su job bronze->silver,
# su tabla en el catálogo y (si source_type = "url") su job de ingesta.
#
# Ejemplo:
#
# datasets = {
#   ventas = {
#     description    = "Ventas diarias por tienda (export del ERP)"
#     owner          = "equipo-comercial"
#     classification = "internal"        # public | internal | confidential | restricted
#     source_type    = "local"           # local (se sube con medallion.py upload) | url
#     format         = "csv"             # csv | json | parquet
#     csv_delimiter  = ";"
#     encoding       = "UTF-8"           # o "ISO-8859-1" para archivos latin-1
#     silver_sql     = "ventas.sql"      # opcional: reglas de negocio en infra/silver_sql/
#     primary_keys   = ["id_venta"]      # nombres tal como quedan en silver (snake_case)
#     dedupe_order_by = ["fecha_actualizacion"]  # opcional: qué duplicado conservar (el mayor)
#     partition_by   = []                # p.ej. ["anio"] si la columna existe
#   }
#   poblacion = {
#     description = "Población por distrito (portal de datos abiertos)"
#     source_type = "url"
#     source_url  = "https://ejemplo.gob/descargas/poblacion.csv"
#     format      = "csv"
#   }
# }
#
# gold_tables = {
#   ventas_por_mes = {
#     description = "Ventas totales por mes y tienda"
#     sql_file    = "ventas_por_mes.sql"   # en infra/gold_sql/
#     inputs      = ["ventas"]             # datasets silver que usa el SQL
#   }
# }

# ---------------------------------------------------------------------------
# Fuente: Kaggle abdelhadiawad/retail-data-warehouse-source-data
#   (descarga: scripts/descargar_dataset.sh). Dos sistemas de origen:
#   CRM (clientes, productos, ventas) y ERP (demografía, país, categorías).
# ---------------------------------------------------------------------------

datasets = {
  crm_cust_info = {
    description     = "CRM: clientes (nombre, estado civil, género, fecha de alta). Origen cust_info.csv"
    classification  = "internal"
    source_type     = "local"
    format          = "csv"
    silver_sql      = "crm_cust_info.sql"
    primary_keys    = ["cst_id"]
    dedupe_order_by = ["cst_create_date"]
  }
  crm_prd_info = {
    description    = "CRM: productos con historial de versiones (coste, línea, vigencia). Origen prd_info.csv"
    classification = "internal"
    source_type    = "local"
    format         = "csv"
    silver_sql     = "crm_prd_info.sql"
    primary_keys   = ["prd_id"]
  }
  crm_sales_details = {
    description    = "CRM: líneas de pedido (cliente, producto, fechas, cantidad, precio). Origen sales_details.csv"
    classification = "internal"
    source_type    = "local"
    format         = "csv"
    silver_sql     = "crm_sales_details.sql"
    primary_keys   = ["sls_ord_num", "sls_prd_key"]
  }
  erp_cust_az12 = {
    description    = "ERP: fecha de nacimiento y género de clientes. Origen CUST_AZ12.csv"
    classification = "internal"
    source_type    = "local"
    format         = "csv"
    silver_sql     = "erp_cust_az12.sql"
    primary_keys   = ["cid"]
  }
  erp_loc_a101 = {
    description    = "ERP: país de cada cliente. Origen LOC_A101.csv"
    classification = "internal"
    source_type    = "local"
    format         = "csv"
    silver_sql     = "erp_loc_a101.sql"
    primary_keys   = ["cid"]
  }
  erp_px_cat_g1v2 = {
    description    = "ERP: categorías y subcategorías de producto. Origen PX_CAT_G1V2.csv"
    classification = "internal"
    source_type    = "local"
    format         = "csv"
    primary_keys   = ["id"]
  }
}

gold_tables = {
  dim_cliente = {
    description = "Un cliente por ID del CRM con datos demográficos y país del ERP"
    sql_file    = "dim_cliente.sql"
    inputs      = ["crm_cust_info", "erp_cust_az12", "erp_loc_a101", "crm_sales_details"]
    columns = [
      { name = "cliente_id", type = "int" },
      { name = "codigo_cliente", type = "string" },
      { name = "nombre", type = "string" },
      { name = "apellido", type = "string" },
      { name = "estado_civil", type = "string" },
      { name = "genero", type = "string" },
      { name = "fecha_nacimiento", type = "date" },
      { name = "fecha_alta", type = "date" },
      { name = "pais", type = "string" },
    ]
  }
  dim_producto = {
    description = "Una ficha vigente por código de producto con línea, categoría y subcategoría"
    sql_file    = "dim_producto.sql"
    inputs      = ["crm_prd_info", "erp_px_cat_g1v2", "crm_sales_details"]
    columns = [
      { name = "codigo_producto", type = "string" },
      { name = "producto", type = "string" },
      { name = "linea", type = "string" },
      { name = "categoria", type = "string" },
      { name = "subcategoria", type = "string" },
      { name = "costo_actual", type = "decimal(12,2)" },
    ]
  }
  dim_fecha = {
    description = "Un día del calendario de ventas para los roles de pedido, envío y vencimiento"
    sql_file    = "dim_fecha.sql"
    inputs      = ["crm_sales_details"]
    columns = [
      { name = "fecha_id", type = "int" },
      { name = "fecha", type = "date" },
      { name = "anio", type = "int" },
      { name = "trimestre", type = "int" },
      { name = "mes", type = "int" },
      { name = "dia", type = "int" },
    ]
  }
  fact_ventas = {
    description = "Una línea por pedido y código de producto con cantidad, precio unitario e importe"
    sql_file    = "fact_ventas.sql"
    inputs      = ["crm_sales_details"]
    columns = [
      { name = "numero_pedido", type = "string" },
      { name = "codigo_producto", type = "string" },
      { name = "cliente_id", type = "int" },
      { name = "fecha_pedido_id", type = "int" },
      { name = "fecha_envio_id", type = "int" },
      { name = "fecha_vencimiento_id", type = "int" },
      { name = "cantidad", type = "int" },
      { name = "precio_unitario", type = "decimal(12,2)" },
      { name = "importe_venta", type = "decimal(12,2)" },
    ]
  }
  ventas_por_mes_categoria = {
    description    = "Pedidos, clientes, unidades, ventas y ticket medio por mes, categoría y subcategoría"
    sql_file       = "ventas_por_mes_categoria.sql"
    inputs         = ["crm_sales_details", "crm_prd_info", "erp_px_cat_g1v2"]
    classification = "internal"
  }
}
