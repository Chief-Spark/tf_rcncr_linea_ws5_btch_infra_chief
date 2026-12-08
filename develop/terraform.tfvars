# ===========================================================================
# env 'develop' -> cuenta Procesos Batch 651706752126 (Redshift Bureau). Stack en trunk/.
# Otra punta: cuenta Reconocer 647096294147 (TF_RCNCR_LINEA_WS5_INFRA).
# ===========================================================================
environment          = "develop"
region               = "us-east-1"
account_id           = "651706752126"
app_id               = "8519" # Reconocer Linea
cost_string          = "1850.CO.600.402014"
permissions_boundary = "BUPolicyForBoundaryDTO"
project              = "rcncr-ws5"
enable_create_role   = true

# --- Cuenta Reconocer (origen de las novedades) ---
# Bucket dev-647096294147-rcncr-ws5-triggers-reconocer-s3 y rol
# BURoleFor-dev-647096294147-rcncr-ws5-redshift-copy-xacct.
reconocer_account_id = "647096294147"
reconocer_stage      = "dev"
novedades_prefix     = "nov/"
ctl_final_name       = "7_tablas_finish000.json" # UNLOAD de un solo archivo: Redshift agrega 000

# --- Redshift Bureau ---
# Cluster procesosbatch, base dba_batch y usuario user_sp: los mismos de
# tf_pesvno y tf_fw_dynbtch en DEV. El rol redshift-bureau-copy ya esta asociado
# al cluster (RITM5556643). Con el cluster definido se crean la regla
# upload-bureau y la Step Function.
redshift_cluster_identifier = "eec-aws-us-eits-procesosbatch-dev-redshift"
redshift_database           = "dba_batch"
redshift_db_user            = "user_sp"
redshift_schema             = "bdm_datos"

# Tablas que se cargan a la vez (Bureau no se pausa: empezar bajo y medir).
carga_max_concurrency = 2
