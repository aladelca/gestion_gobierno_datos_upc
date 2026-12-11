# ---------------------------------------------------------------------------
# Proyecto
# ---------------------------------------------------------------------------

variable "project" {
  description = "Prefijo de todos los recursos (minúsculas, números y guiones)."
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{2,24}$", var.project))
    error_message = "project debe tener 3-25 caracteres (minúsculas, números o guiones) y empezar por letra."
  }
}

variable "owner" {
  description = "Responsable de los datos; se usa en la etiqueta Owner."
  type        = string

  validation {
    condition     = can(regex("^[\\p{L}\\p{N} +\\-=._:/@]{1,256}$", var.owner))
    error_message = "owner es un valor de etiqueta: solo letras, números, espacios y + - = . _ : / @ (sin comas)."
  }
}

variable "environment" {
  description = "Entorno (dev, test, prod)."
  type        = string
  default     = "dev"
}

variable "region" {
  description = "Región AWS. En AWS Academy Learner Lab solo us-east-1 o us-west-2."
  type        = string
  default     = "us-east-1"
}

# ---------------------------------------------------------------------------
# Glue
# ---------------------------------------------------------------------------

variable "glue_role_name" {
  description = "Rol IAM existente que asumen Glue jobs y crawlers. En Learner Lab no se pueden crear roles: se usa LabRole."
  type        = string
  default     = "LabRole"
}

variable "glue_version" {
  description = "Versión de AWS Glue para los jobs Spark."
  type        = string
  default     = "5.0"
}

variable "glue_worker_type" {
  description = "Tipo de worker para jobs Spark."
  type        = string
  default     = "G.1X"
}

variable "glue_number_of_workers" {
  description = "Workers por job Spark (mínimo 2). Más workers = más coste."
  type        = number
  default     = 2

  validation {
    condition     = var.glue_number_of_workers >= 2
    error_message = "Glue necesita al menos 2 workers."
  }
}

variable "glue_timeout_minutes" {
  description = "Tiempo máximo por ejecución de job; protege el presupuesto."
  type        = number
  default     = 30
}

# ---------------------------------------------------------------------------
# S3 y Athena
# ---------------------------------------------------------------------------

variable "enforce_tls_bucket_policy" {
  description = "Añade una bucket policy que rechaza peticiones sin TLS. Ponlo en false solo si la cuenta no permite s3:PutBucketPolicy."
  type        = bool
  default     = true
}

variable "bronze_ia_transition_days" {
  description = "Días tras los cuales los objetos de bronze pasan a STANDARD_IA (0 = desactivado; mínimo 30)."
  type        = number
  default     = 90

  validation {
    condition     = var.bronze_ia_transition_days == 0 || var.bronze_ia_transition_days >= 30
    error_message = "bronze_ia_transition_days debe ser 0 (desactivado) o >= 30."
  }
}

variable "noncurrent_version_expiration_days" {
  description = "Días que se conservan las versiones antiguas de los objetos (versionado)."
  type        = number
  default     = 30
}

variable "athena_bytes_scanned_cutoff" {
  description = "Límite de bytes escaneados por consulta en el workgroup de Athena (control de costes; mínimo 10 MB)."
  type        = number
  default     = 1073741824 # 1 GiB

  validation {
    condition     = var.athena_bytes_scanned_cutoff >= 10485760
    error_message = "El mínimo que acepta Athena es 10485760 bytes (10 MB)."
  }
}

# ---------------------------------------------------------------------------
# Datasets (bronze -> silver) y tablas gold
# ---------------------------------------------------------------------------

variable "datasets" {
  description = "Datasets del lake. La clave es el nombre (snake_case): prefijo en S3 y nombre de tabla en el catálogo."
  type = map(object({
    description    = string
    owner          = optional(string)
    classification = optional(string, "internal") # public | internal | confidential | restricted
    source_type    = optional(string, "local")    # local | url
    source_url     = optional(string)
    format         = optional(string, "csv") # csv | json | parquet
    csv_delimiter  = optional(string, ",")   # un carácter, o "tab"
    encoding       = optional(string, "UTF-8")
    json_multiline = optional(bool, false)
    silver_sql     = optional(string) # reglas de negocio: archivo en infra/silver_sql/
    primary_keys   = optional(list(string), [])
    # Desempate al deduplicar por primary_keys: se conserva la fila con el mayor
    # valor de estas columnas (p.ej. ["fecha_actualizacion"]).
    dedupe_order_by = optional(list(string), [])
    partition_by    = optional(list(string), [])
  }))
  default = {}

  validation {
    condition     = alltrue([for k in keys(var.datasets) : can(regex("^[a-z][a-z0-9_]{0,59}$", k))])
    error_message = "Los nombres de dataset deben ser snake_case: minúsculas, números y _, empezando por letra."
  }

  validation {
    condition     = alltrue([for d in values(var.datasets) : length(d.dedupe_order_by) == 0 || length(d.primary_keys) > 0])
    error_message = "dedupe_order_by solo tiene sentido junto con primary_keys."
  }

  validation {
    condition     = alltrue([for d in values(var.datasets) : contains(["local", "url"], d.source_type)])
    error_message = "source_type debe ser \"local\" o \"url\"."
  }

  validation {
    condition     = alltrue([for d in values(var.datasets) : d.source_type != "url" || can(regex("^https?://", d.source_url))])
    error_message = "Los datasets con source_type = \"url\" necesitan source_url (http:// o https://)."
  }

  validation {
    condition     = alltrue([for d in values(var.datasets) : contains(["csv", "json", "parquet"], d.format)])
    error_message = "format debe ser csv, json o parquet."
  }

  validation {
    condition     = alltrue([for d in values(var.datasets) : length(d.csv_delimiter) == 1 || d.csv_delimiter == "tab"])
    error_message = "csv_delimiter debe ser un único carácter o \"tab\"."
  }

  validation {
    condition     = alltrue([for d in values(var.datasets) : contains(["public", "internal", "confidential", "restricted"], d.classification)])
    error_message = "classification debe ser public, internal, confidential o restricted."
  }
}

variable "gold_tables" {
  description = "Tablas gold. Cada una se calcula con un SQL (infra/gold_sql/<sql_file>) sobre los datasets silver de inputs."
  type = map(object({
    description    = string
    sql_file       = string
    inputs         = list(string)
    owner          = optional(string)
    classification = optional(string, "internal")
    partition_by   = optional(list(string), [])
    # Un esquema explícito delega el catálogo a Terraform. Sin él se usa el crawler.
    columns = optional(list(object({ name = string, type = string })), [])
  }))
  default = {}

  validation {
    condition = alltrue([for t in values(var.gold_tables) :
      length(t.columns) == 0 || (
        length(t.partition_by) == 0 &&
        length(distinct([for c in t.columns : c.name])) == length(t.columns) &&
        alltrue([for c in t.columns : can(regex("^[a-z][a-z0-9_]*$", c.name)) && trimspace(c.type) != ""])
      )
    ])
    error_message = "El esquema explícito requiere columnas únicas en snake_case y tablas sin particiones. El job añade _generated_at."
  }

  validation {
    condition     = alltrue([for k in keys(var.gold_tables) : can(regex("^[a-z][a-z0-9_]{0,59}$", k))])
    error_message = "Los nombres de tabla gold deben ser snake_case: minúsculas, números y _, empezando por letra."
  }

  validation {
    condition     = alltrue([for t in values(var.gold_tables) : length(t.inputs) > 0])
    error_message = "Cada tabla gold necesita al menos un dataset en inputs."
  }

  validation {
    condition     = alltrue(flatten([for t in values(var.gold_tables) : [for i in t.inputs : contains(keys(var.datasets), i)]]))
    error_message = "gold_tables.*.inputs solo puede contener datasets declarados en var.datasets."
  }

  validation {
    condition     = alltrue([for t in values(var.gold_tables) : contains(["public", "internal", "confidential", "restricted"], t.classification)])
    error_message = "classification debe ser public, internal, confidential o restricted."
  }
}
