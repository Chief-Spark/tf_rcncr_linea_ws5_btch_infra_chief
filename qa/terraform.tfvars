# ===========================================================================
# env 'qa' -> cuenta Procesos Batch 124355679563 (Redshift Bureau). Stack en trunk/.
# Otra punta: cuenta Reconocer 667397050561 (TF_RCNCR_LINEA_WS5_INFRA).
# ===========================================================================
environment          = "qa"
region               = "us-east-1"
account_id           = "124355679563"
app_id               = "8519" # Reconocer Linea
cost_string          = "1850.CO.600.402014"
permissions_boundary = "BUPolicyForBoundaryDTO"
project              = "rcncr-ws5"
enable_create_role   = true

# --- Cuenta Reconocer (origen de las novedades) ---
# Bucket qa-667397050561-rcncr-ws5-triggers-reconocer-s3 y rol
# BURoleFor-qa-667397050561-rcncr-ws5-redshift-copy-xacct.
reconocer_account_id = "667397050561"
reconocer_stage      = "qa"
novedades_prefix     = "nov/"
ctl_final_name       = "7_tablas_finish000.json" # UNLOAD de un solo archivo: Redshift agrega 000

# --- Redshift Bureau ---
# PENDIENTE: cluster, base de datos y usuario de carga. Mientras el cluster este
# vacio solo se crean el permiso del bus y el rol redshift-bureau-copy (que hay
# que asociar al cluster Bureau).
redshift_cluster_identifier = ""
redshift_database           = ""
redshift_db_user            = ""
redshift_schema             = "bdm_datos"

# Tablas que se cargan a la vez (Bureau no se pausa: empezar bajo y medir).
carga_max_concurrency = 2
