# Step Function "Upload Bureau": carga en Redshift Bureau las novedades que
# Redshift Reconocer dejo en Triggers_reconocer (cuenta Reconocer).
#
# La arranca la regla upload-bureau con el evento del archivo final
# <novedades_prefix><run_id>/<ctl_final_name>. No procesa datos ni lee S3: le
# ordena a Redshift Bureau, por la Data API, que ejecute dos procedimientos
# (repo A_RCNCR_LN_RDSHFT_PGM) y espera a que cada uno termine:
#   1. sp_registrar_ctl(run_id, s3_uri): COPY del archivo final (role chaining)
#      a la tabla de control: tipo_carga y registros_esperados por tabla.
#   2. Por cada una de las 7 tablas, N a la vez: sp_cargar_tabla(run_id, tabla):
#      COPY a una temporal, compara con registros_esperados y hace FULL
#      (DELETE + INSERT) o DELTA (MERGE) en una sola transaccion. Si el conteo
#      no cuadra, el procedimiento lanza error y la tabla final no cambia.
# La Step Function solo lee el estado de cada orden (FINISHED, FAILED, ABORTED).
locals {
  sfn_redshift_target = {
    ClusterIdentifier = var.redshift_cluster_identifier
    Database          = var.redshift_database
    DbUser            = var.redshift_db_user
  }

  # La Data API rechaza sentencias cuando hay demasiadas activas; se reintenta.
  sfn_data_api_retry = [{
    ErrorEquals     = ["RedshiftData.ActiveStatementsExceededException", "RedshiftData.InternalServerException", "RedshiftData.ThrottlingException"],
    IntervalSeconds = 10,
    MaxAttempts     = 5,
    BackoffRate     = 2
  }]

  # Espera activa de una orden de la Data API: Esperar -> Revisar -> Choice.
  # prefijo: nombre de los estados; siguiente: a donde ir si termino bien.
  sfn_esperar_orden = {
    for prefijo, cfg in {
      Ctl   = { segundos = 10, siguiente = "CargarTablas", fallo = "CtlFallido" }
      Tabla = { segundos = 30, siguiente = "TablaCargada", fallo = "TablaFallida" }
    } :
    prefijo => {
      "Esperar${prefijo}" = {
        Type    = "Wait"
        Seconds = cfg.segundos
        Next    = "Revisar${prefijo}"
      }
      "Revisar${prefijo}" = {
        Type           = "Task"
        Resource       = "arn:aws:states:::aws-sdk:redshiftdata:describeStatement"
        Parameters     = { "Id.$" = "$.orden.id" }
        ResultSelector = { "estado.$" = "$.Status", "detalle.$" = "$" }
        ResultPath     = "$.orden.resultado"
        Retry          = local.sfn_data_api_retry
        Next           = "${prefijo}Termino"
      }
      "${prefijo}Termino" = {
        Type = "Choice"
        Choices = [
          { Variable = "$.orden.resultado.estado", StringEquals = "FINISHED", Next = cfg.siguiente },
          { Variable = "$.orden.resultado.estado", StringEquals = "FAILED", Next = cfg.fallo },
          { Variable = "$.orden.resultado.estado", StringEquals = "ABORTED", Next = cfg.fallo }
        ]
        Default = "Esperar${prefijo}"
      }
    }
  }

  sfn_call = {
    ctl   = "CALL ${var.redshift_schema}.${var.sp_registrar_ctl}(:run_id, :s3_uri)"
    tabla = "CALL ${var.redshift_schema}.${var.sp_cargar_tabla}(:run_id, :tabla)"
  }
}

resource "aws_cloudwatch_log_group" "sfn_upload" {
  count = local.upload_enabled

  name              = "/aws/vendedlogs/states/${local.names.sfn_upload}"
  retention_in_days = 90
}

resource "aws_sfn_state_machine" "upload" {
  count = local.upload_enabled

  name     = local.names.sfn_upload
  role_arn = module.sfn_upload_role[0].role_arn

  definition = jsonencode({
    Comment = "Carga en Redshift Bureau las novedades del archivo final publicado en Triggers_reconocer (cuenta Reconocer)",
    StartAt = "DatosCorrida",
    # Tope de la corrida completa: evita esperas sin fin si una orden se queda colgada.
    TimeoutSeconds = 14400,
    States = merge(
      {
        # El run_id es la carpeta del archivo final: <novedades_prefix><run_id>/<ctl_final_name>.
        DatosCorrida = {
          Type = "Pass"
          Parameters = {
            "run_id.$" = "States.ArrayGetItem(States.StringSplit($.detail.object.key, '/'), 1)"
            "s3_uri.$" = "States.Format('s3://{}/{}', $.detail.bucket.name, $.detail.object.key)"
            tablas     = var.tablas
          }
          Next = "RegistrarCtl"
        }
        # Valores por parametros de la Data API (no se arma SQL con el nombre del archivo).
        RegistrarCtl = {
          Type     = "Task"
          Resource = "arn:aws:states:::aws-sdk:redshiftdata:executeStatement"
          Parameters = merge(local.sfn_redshift_target, {
            Sql = local.sfn_call.ctl
            Parameters = [
              { Name = "run_id", "Value.$" = "$.run_id" },
              { Name = "s3_uri", "Value.$" = "$.s3_uri" }
            ]
            "StatementName.$" = "States.Format('registrar-ctl-{}', $.run_id)"
          })
          ResultSelector = { "id.$" = "$.Id" }
          ResultPath     = "$.orden"
          Retry          = local.sfn_data_api_retry
          Next           = "EsperarCtl"
        }
        CtlFallido = {
          Type  = "Fail"
          Error = "CtlFallido"
          Cause = "Redshift Bureau no pudo registrar el archivo final (ver el detalle de RevisarCtl): no se cargo ninguna tabla."
        }
        CargarTablas = {
          Type           = "Map"
          ItemsPath      = "$.tablas"
          MaxConcurrency = var.carga_max_concurrency
          ItemSelector = {
            "run_id.$" = "$.run_id"
            "tabla.$"  = "$$.Map.Item.Value"
          }
          ItemProcessor = {
            ProcessorConfig = { Mode = "INLINE" }
            StartAt         = "CargarTabla"
            States = merge(
              {
                CargarTabla = {
                  Type     = "Task"
                  Resource = "arn:aws:states:::aws-sdk:redshiftdata:executeStatement"
                  Parameters = merge(local.sfn_redshift_target, {
                    Sql = local.sfn_call.tabla
                    Parameters = [
                      { Name = "run_id", "Value.$" = "$.run_id" },
                      { Name = "tabla", "Value.$" = "$.tabla" }
                    ]
                    "StatementName.$" = "States.Format('cargar-{}-{}', $.tabla, $.run_id)"
                  })
                  ResultSelector = { "id.$" = "$.Id" }
                  ResultPath     = "$.orden"
                  Retry          = local.sfn_data_api_retry
                  Next           = "EsperarTabla"
                }
                TablaCargada = {
                  Type = "Succeed"
                }
                TablaFallida = {
                  Type  = "Fail"
                  Error = "TablaFallida"
                  Cause = "Redshift Bureau no cargo la tabla (conteo distinto o error del COPY; ver el detalle de RevisarTabla). La tabla final quedo como estaba."
                }
              },
              local.sfn_esperar_orden.Tabla
            )
          }
          ResultPath = null
          Next       = "Fin"
        }
        Fin = {
          Type = "Succeed"
        }
      },
      local.sfn_esperar_orden.Ctl
    )
  })

  logging_configuration {
    log_destination        = "${aws_cloudwatch_log_group.sfn_upload[0].arn}:*"
    include_execution_data = false
    level                  = "ERROR"
  }

  tracing_configuration {
    enabled = true
  }

  lifecycle {
    precondition {
      condition     = var.redshift_database != "" && var.redshift_db_user != ""
      error_message = "Con redshift_cluster_identifier definido tambien hay que definir redshift_database y redshift_db_user."
    }
  }
}
