# Lakehouse medallion `retail-dw` en AWS

Organización del dataset público de Kaggle
[retail-data-warehouse-source-data](https://www.kaggle.com/datasets/abdelhadiawad/retail-data-warehouse-source-data)
en una arquitectura medallion (bronze → silver → gold) sobre Amazon S3, en AWS
Academy Learner Lab. **Toda la infraestructura se declara y aplica con
Terraform** (`infra/`); fuera de Terraform solo se suben datos a bronze, se
ejecutan los jobs ya definidos y se hacen consultas de lectura.

```
 CSV (CRM + ERP)                                         Athena (workgroup retail-dw-wg)
      │ scripts/cargar_bronze.sh                                    ▲
      ▼                                                             │
 ┌──────────┐  Glue job bronze-to-silver   ┌──────────┐  Glue job gold  ┌──────────┐
 │  BRONZE  │ ───────────────────────────► │  SILVER  │ ──────────────► │   GOLD   │
 │ crudo e  │  limpieza genérica +         │ Parquet  │  SQL de ventas  │ Parquet  │
 │ inmutable│  reglas SQL de negocio       │ conforme │                 │ negocio  │
 └──────────┘                              └──────────┘                 └──────────┘
      └───────────── Glue Data Catalog: retail_dw_bronze / _silver / _gold ───────────┘
```

## Infraestructura (Terraform, `infra/`)

| Recurso | Nombre |
|---------|--------|
| Buckets S3 (stack CloudFormation gestionado por Terraform) | `retail-dw-{bronze,silver,gold,assets}-<cuenta>` |
| Bases de datos Glue | `retail_dw_bronze`, `retail_dw_silver`, `retail_dw_gold` |
| Glue jobs | `retail-dw-<dataset>-bronze-to-silver` (6), `retail-dw-gold-<tabla>` (5) |
| Crawlers | `retail-dw-{bronze,silver,gold}-crawler` |
| Athena | workgroup `retail-dw-wg` (límite 1 GiB por consulta) |

Todos los buckets son privados, cifrados (SSE-S3), versionados y solo aceptan
TLS. Los buckets se crean con un `aws_cloudformation_stack` porque Learner Lab
bloquea (SCP) una lectura que el recurso `aws_s3_bucket` hace siempre.

## Datasets

| Dataset | Origen | Clave | Reglas de silver (`infra/silver_sql/`) |
|---------|--------|-------|----------------------------------------|
| `crm_cust_info` | `cust_info.csv` | `cst_id` | Estado civil y género legibles; duplicados → el de `cst_create_date` más reciente; sin `cst_id` → cuarentena |
| `crm_prd_info` | `prd_info.csv` | `prd_id` | `prd_key` se separa en `cat_id` + `prd_key`; línea legible; `prd_end_dt` recalculado desde la versión siguiente |
| `crm_sales_details` | `sales_details.csv` | `sls_ord_num`, `sls_prd_key` | Fechas `YYYYMMDD` → DATE (inválidas → NULL); `sales` = cantidad × precio cuando es inconsistente; precio derivado si falta |
| `erp_cust_az12` | `CUST_AZ12.csv` | `cid` | Quita prefijo `NAS`; nacimientos futuros → NULL; género normalizado |
| `erp_loc_a101` | `LOC_A101.csv` | `cid` | Quita `-` del `cid`; países normalizados (`DE` → Germany, `US`/`USA` → United States) |
| `erp_px_cat_g1v2` | `PX_CAT_G1V2.csv` | `id` | Solo limpieza genérica |

Limpieza genérica de todos los datasets: columnas en snake_case, recorte de
espacios, vacíos → NULL, filas vacías eliminadas, deduplicación por clave y
columnas de linaje `_ingest_date`, `_source_file`, `_processed_at`.

## Modelo estrella de ventas

Las cuatro tablas externas de `retail_dw_gold` tienen un esquema declarado en Terraform.
Cada job lee Silver y escribe Parquet en el prefijo Gold de su tabla.

| Tabla | Grano y clave | Contenido |
|-------|---------------|-----------|
| `fact_ventas` | Una línea por `(numero_pedido, codigo_producto)` | Cliente, fechas de pedido, envío y vencimiento, cantidad, precio unitario e importe de la línea |
| `dim_cliente` | Una fila por `cliente_id` | Datos del CRM con país y fecha de nacimiento del ERP |
| `dim_producto` | Una fila por `codigo_producto` | Última ficha del CRM (dimensión tipo 1), categoría, subcategoría, línea y costo actual |
| `dim_fecha` | Una fila por `fecha_id` | Calendario diario entre la primera y la última fecha de las tres funciones de fecha, con año, trimestre y mes |

Las ventas conservan el precio registrado en cada pedido. Los códigos vendidos que todavía
carecen de ficha aparecen en la dimensión correspondiente. El ID de fecha `0` representa
una fecha desconocida y permite incluir esas líneas en los totales.
El crawler Gold sigue publicando el agregado `ventas_por_mes_categoria`.

En Athena, selecciona la base `retail_dw_gold` y el workgroup `retail-dw-wg`.
Esta consulta calcula ventas por año de pedido, país del cliente y categoría del producto.

```sql
SELECT f.anio, c.pais, p.categoria,
       SUM(v.cantidad) AS unidades, SUM(v.importe_venta) AS ventas
FROM fact_ventas v
JOIN dim_cliente c ON v.cliente_id = c.cliente_id
JOIN dim_producto p ON v.codigo_producto = p.codigo_producto
JOIN dim_fecha f ON v.fecha_pedido_id = f.fecha_id
GROUP BY f.anio, c.pais, p.categoria
ORDER BY ventas DESC;
```

### Desplegar y cargar la estrella con Terraform

Desde la raíz del repositorio, el lanzador pasa las credenciales de `.env` al proceso
de Terraform. La carga usa AWS CLI v2 para ejecutar los jobs y requiere que los seis
datasets Silver tengan archivos Parquet.

```bash
TF="python3 scripts/terraform_aws.py"
$TF -chdir=infra init
$TF -chdir=infra plan -out=tfplan
$TF -chdir=infra apply tfplan
$TF -chdir=infra/carga_estrella init
$TF -chdir=infra/carga_estrella plan -out=tfplan
$TF -chdir=infra/carga_estrella apply -parallelism=2 tfplan
```

El estado local en `infra/carga_estrella/` registra las cargas completadas.
Cuando cambien los datos de Silver, actualiza `lote_silver` en el plan de carga
(por ejemplo, `-var='lote_silver=2026-12-10-02'`) y conserva ese valor para
el mismo lote. Un cambio del SQL desplegado también vuelve a cargar la tabla.
Comprueba el resultado en Athena con [los controles de grano, conciliación e integridad](infra/tests/estrella_athena.sql).

## Gobierno

- **Etiquetas** en todos los recursos: `Project`, `Owner`, `Environment`, `ManagedBy=terraform`, `Architecture`, `Layer`, y en los jobs `Dataset`/`GoldTable` y `DataClassification` (todo `internal`).
- **Linaje**: cada objeto de bronze guarda en sus metadatos el sha256 y el origen; cada fila de silver, su archivo y fecha de carga.
- **Calidad**: cada job escribe un reporte en `s3://retail-dw-assets-<cuenta>/quality/` (filas leídas, descartadas, en cuarentena, duplicadas y nulos por columna); las filas con clave nula se guardan en `quarantine/`.
- **Inmutabilidad**: bronze nunca se sobrescribe; silver y gold se reconstruyen de forma idempotente desde la capa anterior.

## Cómo reproducirlo

Requisitos: Terraform ≥ 1.9, AWS CLI v2, Python 3 y credenciales de Learner Lab
en `.env` (formato en `.env.example`; caducan cada ~4 h). La CLI `medallion.py`
vive en la skill de Claude Code `.claude/skills/medallion-s3/`.

```bash
M="python3 .claude/skills/medallion-s3/scripts/medallion.py"
$M check-env                         # valida credenciales
$M tf init && $M tf test             # pruebas offline (proveedor simulado)
$M tf plan -out=tfplan               # revisar el plan
$M tf apply tfplan
./scripts/descargar_dataset.sh       # descarga el zip de Kaggle a data/ (ignorado por git)
./scripts/cargar_bronze.sh           # sube cada CSV a bronze
$M pipeline                          # bronze → silver → gold + crawlers
$M query "SELECT * FROM ventas_por_mes_categoria ORDER BY mes LIMIT 20" --layer gold
```

El estado de Terraform (`infra/terraform.tfstate`) es local y no se versiona:
sin él Terraform pierde el rastro de los recursos.
