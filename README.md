## Blood Donations AWS - Pipeline de datos

Proyecto de practica que monta un pipeline en AWS para ingestar, almacenar y procesar donaciones de sangre. 
El flujo usa Kinesis Data Streams -> Firehose -> S3 (raw) -> Glue (ETL) -> S3 (processed) y deja las tablas listas para consultar en Athena.

## Objetivo

- Simular streaming de donaciones de sangre.
- Guardar datos crudos en S3 con particionado dinamico.
- Generar agregaciones diarias por pais/region y un inventario por tipo de sangre.
- Facilitar analitica con AWS Glue y Athena.

## Arquitectura (resumen)

1. `kinesis_blood_donations.py` envia registros al stream `blood-donations-stream`.
2. Firehose consume el stream y ejecuta `lambda_function.py` para enriquecer y particionar.
3. Firehose escribe en S3 (prefijo `raw/blood_donations/...`).
4. Glue Crawler crea la tabla RAW en el Catalogo.
5. Glue Jobs (`blood_aggregation_daily.py`, `blood_type_inventory.py`) procesan y escriben a `processed/`.
6. Crawlers finales crean tablas procesadas para Athena.

## Contenido principal

- `blood_donations.csv`: dataset base.
- `convert_blood_donations_to_json.py`: convierte CSV a JSON Lines para Kinesis.
- `kinesis_blood_donations.py`: productor que envia datos al stream.
- `lambda_function.py`: Lambda para Firehose (enriquecimiento y particionado).
- `blood_aggregation_daily.py`: ETL Glue (agregacion diaria por pais/region).
- `blood_type_inventory.py`: ETL Glue (inventario por tipo de sangre).
- `setup-blood-donations-pipeline.ps1`: crea toda la infraestructura en AWS.
- `cleanup-blood-donations.ps1`: elimina recursos creados.

## Requisitos

- AWS CLI configurado (`aws configure`) con credenciales validas.
- Rol IAM `LabRole` disponible en la cuenta (usado por Glue/Lambda/Firehose).
- Python 3.12 (para scripts locales).
- PowerShell (para los scripts de provisionamiento).

Opcional:
- `uv` para gestionar el entorno virtual (ver `uv.md`).

## Ejecucion paso a paso

### 1) (Opcional) Crear entorno y dependencias

```powershell
python -m venv .venv
.venv\Scripts\activate
pip install boto3 loguru
```

### 2) (Opcional) Regenerar JSON Lines desde el CSV

```powershell
python .\convert_blood_donations_to_json.py
```

Esto crea `blood_donations.json` con hasta 10,000 registros.

### 3) (Opcional) Reempaquetar la Lambda

Si necesitas regenerar el zip:

```powershell
Compress-Archive -Path .\lambda_function.py -DestinationPath .\blood_firehose.zip -Force
```

### 4) Crear infraestructura y ejecutar el pipeline

Ejecuta el script principal (tarda 20-30 min aprox):

```powershell
.\setup-blood-donations-pipeline.ps1
```

Este script:
- Crea stream de Kinesis, bucket S3, funcion Lambda y Firehose.
- Envia los datos al stream.
- Crea base de datos y crawlers en Glue.
- Lanza jobs de Glue para generar agregaciones.

### 5) Consultar resultados en Athena

1. En Athena, define el result location: `s3://<bucket>/athena-results/`.
2. Consulta las tablas creadas en Glue:
   - RAW (datos crudos de Firehose).
   - `daily_by_country` (agregacion diaria).
   - `blood_type_inventory` (inventario por tipo de sangre).

## Ejecucion manual del productor (solo streaming)

Si ya existe el stream y Firehose:

```powershell
python .\kinesis_blood_donations.py
```

## Limpieza de recursos

Para borrar todos los recursos creados:

```powershell
.\cleanup-blood-donations.ps1
```

## Notas

- El bucket se crea como `datalake-blood-donations-<ACCOUNT_ID>`.
- Region por defecto: `us-east-1`.
- El particionado en S3 usa `country_code`, `region` y `processing_date`.
