# Estructura del repositorio Terraform

Este repositorio organiza la infraestructura por ambientes y separa el codigo compartido de los valores especificos de cada entorno.

## Carpetas

### trunk/
Archivos Terraform compartidos entre todos los ambientes. Versiona aqui los recursos comunes, por ejemplo:
- Archivos .tf de Lambdas, policies IAM, buckets S3 y modulos reutilizables
- Archivos base como provider.tf y variables.tf (backend.tf NO: va en cada ambiente)

Antes de cada despliegue, el pipeline copia el contenido de trunk/ hacia la carpeta del ambiente correspondiente.

### develop/, qa/, demo/, production/
Cada carpeta representa un ambiente de despliegue. Manten en cada una el archivo terraform.tfvars con los valores de las variables de ese ambiente (account_id, region, tags, nombres de recursos, etc.).

Los archivos .tf dentro de estas carpetas provienen de trunk/ durante el pipeline. Evita editarlos directamente en la carpeta del ambiente; realiza los cambios en trunk/. Unica excepcion: `backend.tf`, que es propio de cada ambiente (state en la cuenta del ambiente).

## Flujo de trabajo

1. Desarrolla y versiona los cambios de infraestructura en trunk/.
2. Define o actualiza las variables de cada ambiente en <ambiente>/terraform.tfvars.
3. El job de Jenkins ejecuta `cp -r trunk/* <ambiente>/` en before_deploy y luego corre terraform dentro de la carpeta del ambiente.

## Documentacion de referencia

- [TERRAFORM - Proceso de versionamiento y despliegue](https://pages.experian.local/spaces/GDLC/pages/1235654713/TERRAFORM+-+Proceso+de+versionamiento+y+despliegue)
- [Nomenclaturas para la Region SPLatam](https://pages.experian.local/spaces/ESCCFT/pages/1903352398/Nomenclaturas+para+la+Regi%C3%B3n+SPLatam)

## Que despliega este repo

Cuenta **Procesos Batch** (Redshift Bureau) de Reconocer Master En Linea. Es la
otra punta de `TF_RCNCR_LINEA_WS5_INFRA` (cuenta Reconocer): cuando Redshift
Reconocer termina el UNLOAD de las 7 tablas y escribe
`nov/<run_id>/7_tablas_finish000.json`, la cuenta Reconocer reenvia ese evento al
bus `default` de esta cuenta y aqui se cargan las mismas novedades en Redshift
Bureau.

```
Cuenta Reconocer                        Esta cuenta (Batch)
regla -fwd-batch-event  ─────────────►  bus default (permiso: eventbridge.tf)
                                          │
                                        regla -upload-bureau-event
                                          │
                                        Step Function -upload-bureau-sfn
                                          1. CALL sp_registrar_ctl_novedad(run_id, s3_uri)
                                          2. por tabla (N a la vez):
                                             CALL sp_cargar_novedad(run_id, tabla)
                                          │  (Redshift Data API)
                                        Redshift Bureau
                                          COPY desde Triggers_reconocer con role chaining:
                                          redshift-bureau-copy (aqui) -> redshift-copy-xacct (Reconocer)
```

| Archivo | Recurso |
|---|---|
| `eventbridge.tf` | Permiso del bus `default` para la cuenta Reconocer y regla `<prefijo>-upload-bureau-event` |
| `stepfunctions.tf` | Step Function `<prefijo>-upload-bureau-sfn` y su log group |
| `iam.tf` | Roles `redshift-bureau-copy`, `evb-upload-bureau` y `sfn-upload-bureau` |

Contrato de los procedimientos de Redshift: [docs/CONTRATO-REDSHIFT-BUREAU.md](docs/CONTRATO-REDSHIFT-BUREAU.md).

### Ambientes y cuentas

| Ambiente | Cuenta Batch | Stage | Tag `Environment` | Cuenta Reconocer (stage) | State |
|---|---|---|---|---|---|
| develop | 651706752126 | dev | dev | 647096294147 (dev) | `dto-terraform-651706752126` |
| qa | 124355679563 | qa | tst | 667397050561 (qa) | `dto-terraform-124355679563` |
| demo | 311141534073 | stg | stg | 453645298399 (stg) | `dto-terraform-311141534073` |
| production | 324037294240 | prd | prd | 696708350333 (pro) | `dto-terraform-324037294240` |

### Despliegue por fases

1. **Ya:** con `redshift_cluster_identifier = ""` se crean solo el permiso del
   bus y el rol `BURoleFor-<stage>-<cuenta>-rcncr-ws5-redshift-bureau-copy`.
   - Ese nombre es el que espera la cuenta Reconocer (`redshift_bureau_role_arn`).
     No cambiarlo sin cambiarlo alla.
   - Despues, el administrador de Redshift Bureau **asocia el rol al cluster**.
2. **Cuando se tengan el cluster, la base y el usuario de carga** (y los
   procedimientos esten creados): se llenan en `<ambiente>/terraform.tfvars` y
   se crean la regla, la Step Function y sus roles.
