# Configuración general del lakehouse (sin secretos: se versiona en git).
project = "retail-dw"
owner   = "Adrian Alarcon"
region  = "us-east-1"

# Learner Lab: Glue usa el rol existente LabRole (no se pueden crear roles).
glue_role_name = "LabRole"

# Ajustes opcionales (valores por defecto en variables.tf):
# glue_version              = "5.0"
# glue_number_of_workers    = 2
# glue_timeout_minutes      = 30
# bronze_ia_transition_days = 90
