# Ejecutar después de materializar Silver. El estado de la carga es independiente
# para poder desplegar el catálogo desde cero antes de que lleguen los datos.
terraform {
  required_version = ">= 1.9"
}

data "terraform_remote_state" "lake" {
  backend = "local"
  config  = { path = "${path.module}/../terraform.tfstate" }
}

variable "lote_silver" {
  description = "Identificador del lote Silver. Cambiarlo reconstruye las cuatro tablas."
  type        = string
  default     = "inicial"
}

resource "terraform_data" "carga" {
  for_each = toset(["dim_cliente", "dim_producto", "dim_fecha", "fact_ventas"])

  triggers_replace = {
    lote   = var.lote_silver
    job    = data.terraform_remote_state.lake.outputs.gold_tables[each.key].job
    ruta   = data.terraform_remote_state.lake.outputs.gold_tables[each.key].gold_path
    sql    = data.terraform_remote_state.lake.outputs.gold_tables[each.key].sql_sha256
    script = data.terraform_remote_state.lake.outputs.gold_tables[each.key].script_sha256
  }

  provisioner "local-exec" {
    command = "sh \"${path.module}/ejecutar.sh\""
    environment = {
      GLUE_JOB   = self.triggers_replace.job
      AWS_REGION = data.terraform_remote_state.lake.outputs.region
    }
  }
}
