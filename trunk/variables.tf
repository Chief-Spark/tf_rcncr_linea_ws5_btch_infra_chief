variable "region" {
  description = "AWS region"
  type        = string
}

variable "environment" {
  description = "Environment name (develop, qa, demo, production)"
  type        = string
}

variable "account_id" {
  description = "Cuenta Procesos Batch donde se despliega el stack (Redshift Bureau)"
  type        = string
}

variable "app_id" {
  description = "Application ID for tagging"
  type        = string
}

variable "cost_string" {
  description = "Cost string for billing"
  type        = string
  default     = ""
}

variable "permissions_boundary" {
  description = "IAM permissions boundary policy name"
  type        = string
}

variable "project" {
  description = "Project identifier"
  type        = string
}

variable "enable_create_role" {
  description = "Toggle role creation in the eits-tf-aws-iam module."
  type        = bool
  default     = true
}

# --- Provider assume role (injected by Jenkins as TF_VAR_*) ---
variable "assume_role_arn" {
  description = "IAM role ARN the AWS provider assumes (Jenkins TF_VAR_assume_role_arn)"
  type        = string
  default     = ""
}

variable "assume_role_external_id" {
  description = "External ID for the provider assume role (Jenkins TF_VAR_assume_role_external_id)"
  type        = string
  default     = ""
}

# --- Cuenta Reconocer (origen de las novedades) ---
variable "reconocer_account_id" {
  description = "Cuenta Reconocer del mismo ambiente: dueña del bucket Triggers_reconocer y del rol redshift-copy-xacct (TF_RCNCR_LINEA_WS5_INFRA)."
  type        = string

  validation {
    condition     = can(regex("^[0-9]{12}$", var.reconocer_account_id))
    error_message = "reconocer_account_id debe ser un ID de cuenta AWS (12 digitos)."
  }
}

variable "reconocer_stage" {
  description = "Stage en los nombres de la cuenta Reconocer (dev, qa, stg, pro). Arma el nombre del bucket Triggers_reconocer y del rol redshift-copy-xacct."
  type        = string
}

variable "novedades_prefix" {
  description = "Carpeta de Triggers_reconocer donde llega cada corrida: <prefijo><run_id>/. Igual que en la cuenta Reconocer."
  type        = string
  default     = "nov/"
}

variable "ctl_final_name" {
  description = "Archivo de control que escribe Redshift Reconocer al terminar las 7 tablas. Es el unico que dispara la carga. Igual que en la cuenta Reconocer."
  type        = string
  default     = "7_tablas_finish000.json"
}

# --- Redshift Bureau ---
# Mientras redshift_cluster_identifier este vacio solo se crean el permiso del
# bus y los roles (el de COPY ya sirve para probar el role chaining a mano).
variable "redshift_cluster_identifier" {
  description = "Identificador del cluster Redshift Bureau (provisionado). Vacio = no se crean la Step Function Upload ni su regla."
  type        = string
  default     = ""
}

variable "redshift_database" {
  description = "Base de datos de Redshift Bureau donde estan las 7 tablas."
  type        = string
  default     = ""
}

variable "redshift_db_user" {
  description = "Usuario de base de datos con el que la Step Function ejecuta los procedimientos (credenciales temporales: redshift:GetClusterCredentials, sin Secrets Manager)."
  type        = string
  default     = ""
}

variable "redshift_schema" {
  description = "Esquema de los procedimientos de carga en Redshift Bureau."
  type        = string
  default     = "bdm_datos"
}

variable "sp_registrar_ctl" {
  description = "Procedimiento que lee el archivo final (COPY con role chaining) y lo guarda en la tabla de control: CALL <esquema>.<sp>(run_id, s3_uri)."
  type        = string
  default     = "sp_registrar_ctl_novedad"
}

variable "sp_cargar_tabla" {
  description = "Procedimiento que carga una tabla: COPY a temporal, compara con registros_esperados y hace FULL (DELETE + INSERT) o DELTA (MERGE): CALL <esquema>.<sp>(run_id, tabla)."
  type        = string
  default     = "sp_cargar_novedad"
}

variable "sp_log_error" {
  description = "Procedimiento que la Step Function llama cuando un paso falla, para dejarlo en el historial: CALL <esquema>.<sp>(run_id, tabla, error, causa)."
  type        = string
  default     = "sp_log_novedad"
}

variable "tablas" {
  description = "Las 7 tablas que se cargan en Redshift Bureau (mismos nombres que las carpetas data/<tabla>/ del UNLOAD)."
  type        = list(string)
  default = [
    "mat_info_basica",
    "mat_info_ubicacion",
    "mat_info_actividad_economica",
    "mat_ubicacion_agregada",
    "mat_info_contactabilidad",
    "mat_info_punto_interes",
    "mat_info_movilidad",
  ]
}

variable "carga_max_concurrency" {
  description = "Tablas que se cargan a la vez en Redshift Bureau. Bureau no se pausa y atiende consultas: empezar bajo y ajustar con lo medido en DEV."
  type        = number
  default     = 2

  validation {
    condition     = var.carga_max_concurrency >= 1 && var.carga_max_concurrency <= 7
    error_message = "carga_max_concurrency debe estar entre 1 y 7."
  }
}
