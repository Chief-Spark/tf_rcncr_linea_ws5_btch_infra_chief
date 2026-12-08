# Contrato con Redshift Bureau — carga de novedades

Lo que la Step Function `<prefijo>-upload-bureau-sfn` espera de Redshift Bureau.
Los procedimientos y tablas van en los repos de los SP de producto Batch, que
despliegan en Redshift Bureau (cluster procesosbatch, base `dba_batch`), paquete
`deploy/redshift/reconocer` (HU SLCOPRBA-1579; la copia es la HU SLCOPRBA-2263).
No en los `A_RCNCR_LN_RDSHFT_*`: esos despliegan en Redshift Reconocer. Los
`A_RCNCR_LN_BR_RDSHFT_*` (RITM5493961) no tienen onboarding Redshift en DevSecOps.

- `SP_RCNCR_BTCH_RDSHFT_STRCT`: tablas de control, de llaves, de configuracion,
  historial `ctl_novedad_carga` y las 7 `mat_*` en `bdm_datos`.
- `SP_RCNCR_BTCH_RDSHFT_PGM`: `sp_registrar_ctl_novedad`, `sp_cargar_novedad` y
  `sp_log_novedad`.
- `SP_RCNCR_BTCH_RDSHFT_DT`: llaves de las 7 tablas y configuracion por ambiente.

Nombres de ejemplo en DEV. En otros ambientes cambian el stage y las cuentas
(ver README).

---

## 1. Que hace la Step Function

1. Toma el `run_id` de la carpeta del archivo final (`nov/<run_id>/7_tablas_finish000.json`; Redshift Reconocer le agrega `000` al UNLOAD de un solo archivo).
2. `CALL bdm_datos.sp_registrar_ctl_novedad(:run_id, :s3_uri)`.
3. Por cada una de las 7 tablas, 2 a la vez (`carga_max_concurrency`):
   `CALL bdm_datos.sp_cargar_novedad(:run_id, :tabla)`.
4. Cada 10 s (registro) o 30 s (tablas) pregunta a la Data API como va la orden:
   - `FINISHED`: sigue con la siguiente.
   - `FAILED` o `ABORTED`: la corrida termina en falla.
5. Si algo falla (orden `FAILED`/`ABORTED` o excepcion de un paso), antes de
   terminar en falla llama una vez, sin esperar,
   `CALL bdm_datos.sp_log_novedad(:run_id, :tabla, :error, :causa)`, con
   `tabla = 'ctl_novedad'` en el registro o la tabla del paso que fallo. Asi
   quedan en `ctl_novedad_carga` los fallos que el procedimiento no alcanza a
   registrar (orden abortada o que ni arranco).

Los valores van como **parametros de la Data API** (`:run_id`, `:tabla`), no
pegados al SQL. La Step Function no lee S3 ni valida datos: **Redshift valida y
lanza error si algo no cuadra**.

Conexion: Data API con `ClusterIdentifier` + `DbUser` (credenciales temporales,
sin Secrets Manager).

---

## 2. Acceso al bucket de la cuenta Reconocer (role chaining)

Todo COPY usa los dos roles, separados por coma:

```sql
IAM_ROLE 'arn:aws:iam::651706752126:role/BURoleFor-dev-651706752126-rcncr-ws5-redshift-bureau-copy,arn:aws:iam::647096294147:role/BURoleFor-dev-647096294147-rcncr-ws5-redshift-copy-xacct'
```

- **El primero** lo crea este repo y **hay que asociarlo al cluster Bureau**.
- **El segundo** ya existe en la cuenta Reconocer. Solo confia en el primero y
  es el unico que puede leer `dev-647096294147-rcncr-ws5-triggers-reconocer-s3`
  y su CMK.

---

## 3. `sp_registrar_ctl_novedad(run_id VARCHAR, s3_uri VARCHAR)`

Guarda el archivo final en una tabla de control. Asi `sp_cargar_novedad` sabe
el `tipo_carga` y cuantas filas esperar.

```sql
-- STRCT
CREATE TABLE IF NOT EXISTS bdm_datos.ctl_novedad (
  run_id      VARCHAR(64),
  tipo_carga  VARCHAR(10),
  fecha_fin   VARCHAR(30),
  dominios    SUPER,            -- [{nombre, s3_path, registros_esperados}, ...]
  registrado  TIMESTAMP DEFAULT GETDATE()
);

-- Dentro del procedimiento (el COPY con la ruta variable va con EXECUTE)
DELETE FROM bdm_datos.ctl_novedad WHERE run_id = :run_id;   -- re-ejecucion
COPY bdm_datos.ctl_novedad (run_id, tipo_carga, fecha_fin, dominios)
FROM :s3_uri
IAM_ROLE '<rol bureau-copy>,<rol copy-xacct>'
FORMAT JSON 'auto';
```

Debe fallar (`RAISE EXCEPTION`) si:
- el `run_id` del archivo no es el recibido;
- `tipo_carga` no es `FULL` ni `DELTA`;
- no vienen las 7 tablas.

---

## 4. `sp_cargar_novedad(run_id VARCHAR, tabla VARCHAR)`

Un solo procedimiento para las 7 tablas. Arma el SQL con `EXECUTE` a partir del
nombre de la tabla. Todo en **una transaccion**:

1. Lee de `ctl_novedad` el `tipo_carga` y los `registros_esperados` de la tabla.
2. Crea la tabla temporal: `pk`, `sk`, (en d5/d7 `tipo_identificacion`,
   `numero_identificacion`) y las columnas de la tabla final, en el orden del CSV.
3. **COPY** de `s3://<triggers>/nov/<run_id>/data/<tabla>/` a la temporal:
   `FORMAT AS CSV IGNOREHEADER 1 GZIP` con el role chaining de la seccion 2.
4. **Compara** las filas de la temporal con `registros_esperados`. Si no
   cuadran: `RAISE EXCEPTION` (la orden queda `FAILED` y la tabla final no cambia).
5. Carga la tabla final:
   - **FULL:** `DELETE FROM <tabla>` + `INSERT ... SELECT DISTINCT ...`. Nunca
     `TRUNCATE`: confirma la transaccion en el acto y la tabla quedaria vacia
     mientras otros la consultan (Bureau no se pausa).
   - **DELTA:** `MERGE` por la llave de la tabla (seccion 5), con
     `SELECT DISTINCT` en el origen.

Las columnas se leen del catalogo (`svv_columns`), no se escriben a mano.

---

## 5. Tabla de llaves (STRCT + DT)

```sql
CREATE TABLE IF NOT EXISTS bdm_datos.ctl_novedad_llave (
  tabla  VARCHAR(64),
  llave  VARCHAR(512)   -- columnas del ON del MERGE, separadas por coma
);
```

| Tabla | Llave |
|---|---|
| `mat_info_basica` | `id` |
| `mat_info_ubicacion` | `id` |
| `mat_info_actividad_economica` | `info_basica_id, ciiu` |
| `mat_ubicacion_agregada` | `info_basica, tipo_identificacion, numero_identificacion, ubicacion_dato, ubicacion_codigodane, ubicacion_ciudad, ubicacion_departamento` |
| `mat_info_contactabilidad` | `ubicacion_id` |
| `mat_info_punto_interes` | `id, ubicacion_id` |
| `mat_info_movilidad` | `id` |

En `mat_ubicacion_agregada`, si alguna columna de la llave puede ser NULL,
comparar con `COALESCE(...)` en el `ON`.

---

## 6. Usuario de carga

Usuario de base de datos (`redshift_db_user`) con:
- `EXECUTE` sobre los dos procedimientos;
- `SELECT, INSERT, DELETE, UPDATE` sobre las 7 tablas y las de control;
- `CREATE TEMP` en la base.

La Step Function obtiene credenciales temporales para ese usuario
(`redshift:GetClusterCredentials`).

---

## 7. Pendiente de verificar en DEV

1. La Data API acepta parametros (`:run_id`) en un `CALL`.
2. `COPY ... FORMAT JSON 'auto'` carga el arreglo `dominios` en la columna `SUPER`.
3. Cuanto tarda cada tabla, para ajustar `carga_max_concurrency`.
