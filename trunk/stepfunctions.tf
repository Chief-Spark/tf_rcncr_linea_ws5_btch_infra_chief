# Step Function "Upload Bureau": carga en Redshift Bureau las novedades que
# Redshift Reconocer dejo en Triggers_reconocer (cuenta Reconocer).
#
# La arranca la regla upload-bureau con el evento del archivo final
# <novedades_prefix><run_id>/<ctl_final_name>. No procesa datos ni lee S3: le
# ordena a Redshift Bureau, por la Data API, que ejecute los procedimientos
# (repo SP_RCNCR_BTCH_RDSHFT_PGM) y espera a que cada uno termine:
#   1. sp_registrar_ctl(run_id, s3_uri): COPY del archivo final (role chaining)
#      a la tabla de control: tipo_carga y registros_esperados por tabla.
#   2. Por cada una de las 7 tablas, N a la vez: sp_cargar_tabla(run_id, tabla):
#      COPY a una temporal, compara con registros_esperados y hace FULL
#      (DELETE + INSERT) o DELTA (MERGE) en una sola transaccion. Si el conteo
#      no cuadra, el procedimiento lanza error y la tabla final no cambia.
# La Step Function solo lee el estado de cada orden (FINISHED, FAILED, ABORTED).
#
# Si algo falla (la orden termina FAILED o ABORTED, o un paso de la Step
# Function lanza excepcion), antes de terminar en falla llama a
# sp_log_error(run_id, tabla, error, causa) para que quede en el historial
# bdm_datos.ctl_novedad_carga: la fila EN_PROCESO pasa a ERROR, o se agrega una
# fila ERROR si el procedimiento ni siquiera arranco. Si el procedimiento ya
# dejo su ERROR, no cambia nada. Es una sola orden sin espera: si el registro
# falla, la corrida termina en falla igual.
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
      Ctl   = { segundos = 10, siguiente = "CargarTablas" }
      Tabla = { segundos = 30, siguiente = "TablaCargada" }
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
        Catch          = local.sfn_catch[prefijo]
        Next           = "${prefijo}Termino"
      }
      "${prefijo}Termino" = {
        Type = "Choice"
        Choices = [
          { Variable = "$.orden.resultado.estado", StringEquals = "FINISHED", Next = cfg.siguiente },
          {
            And = [
              { Or = local.sfn_estado_fallido },
              { Variable = "$.orden.resultado.detalle.Error", IsPresent = true }
            ]
            Next = "ErrorOrden${prefijo}"
          },
          { Or = local.sfn_estado_fallido, Next = "OrdenSinDetalle${prefijo}" }
        ]
        Default = "Esperar${prefijo}"
      }
      # Las tres salidas de falla dejan $.fallo = { error, causa } (nunca vacios:
      # la Data API no acepta parametros vacios) y van a Log<prefijo>.
      "ErrorOrden${prefijo}" = {
        Type = "Pass"
        Parameters = {
          "error.$" = "$.orden.resultado.estado"
          "causa.$" = "States.Format('Data API {}: {}', $.orden.resultado.estado, $.orden.resultado.detalle.Error)"
        }
        ResultPath = "$.fallo"
        Next       = "Log${prefijo}"
      }
      "OrdenSinDetalle${prefijo}" = {
        Type = "Pass"
        Parameters = {
          "error.$" = "$.orden.resultado.estado"
          causa     = "La orden de la Data API termino sin detalle de error"
        }
        ResultPath = "$.fallo"
        Next       = "Log${prefijo}"
      }
      "Excepcion${prefijo}" = {
        Type = "Pass"
        Parameters = {
          "error.$" = "$.excepcion.Error"
          "causa.$" = "States.Format('Excepcion en la Step Function: {}', $.excepcion.Cause)"
        }
        ResultPath = "$.fallo"
        Next       = "Log${prefijo}"
      }
    }
  }

  sfn_estado_fallido = [
    { Variable = "$.orden.resultado.estado", StringEquals = "FAILED" },
    { Variable = "$.orden.resultado.estado", StringEquals = "ABORTED" }
  ]

  # Excepcion de un paso (ya agotados los reintentos): se guarda en $.excepcion
  # y se registra con sp_log_error antes de terminar en falla.
  sfn_catch = {
    for prefijo in ["Ctl", "Tabla"] :
    prefijo => [{ ErrorEquals = ["States.ALL"], ResultPath = "$.excepcion", Next = "Excepcion${prefijo}" }]
  }

  # Orden que registra la falla. tabla = 'ctl_novedad' en el registro (el mismo
  # nombre que usa sp_registrar_ctl en el historial) o la tabla del Map.
  sfn_log_parametros = {
    Ctl   = { Name = "tabla", Value = "ctl_novedad" }
    Tabla = { Name = "tabla", "Value.$" = "$.tabla" }
  }
  sfn_log = {
    for prefijo, fallo in { Ctl = "CtlFallido", Tabla = "TablaFallida" } :
    prefijo => {
      Type     = "Task"
      Resource = "arn:aws:states:::aws-sdk:redshiftdata:executeStatement"
      Parameters = merge(local.sfn_redshift_target, {
        Sql = local.sfn_call.log
        Parameters = [
          { Name = "run_id", "Value.$" = "$.run_id" },
          local.sfn_log_parametros[prefijo],
          { Name = "error", "Value.$" = "$.fallo.error" },
          { Name = "causa", "Value.$" = "$.fallo.causa" }
        ]
        "StatementName.$" = "States.Format('log-${lower(prefijo)}-{}', $.run_id)"
      })
      ResultPath = null
      Retry      = local.sfn_data_api_retry
      # Si no se pudo registrar, la corrida termina en falla igual.
      Catch = [{ ErrorEquals = ["States.ALL"], ResultPath = null, Next = fallo }]
      Next  = fallo
    }
  }

  sfn_call = {
    ctl   = "CALL ${var.redshift_schema}.${var.sp_registrar_ctl}(:run_id, :s3_uri)"
    tabla = "CALL ${var.redshift_schema}.${var.sp_cargar_tabla}(:run_id, :tabla)"
    log   = "CALL ${var.redshift_schema}.${var.sp_log_error}(:run_id, :tabla, :error, :causa)"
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
          Catch          = local.sfn_catch.Ctl
          Next           = "EsperarCtl"
        }
        LogCtl = local.sfn_log.Ctl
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
                  Catch          = local.sfn_catch.Tabla
                  Next           = "EsperarTabla"
                }
                LogTabla = local.sfn_log.Tabla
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
