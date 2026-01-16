# ============================================
# Script de Configuracion
# ============================================

Write-Host "=== INICIANDO CONFIGURACION AUTOMATICA DEL PIPELINE ===" -ForegroundColor Green
Write-Host "Este script puede tardar 20-30 minutos en completarse" -ForegroundColor Yellow
Write-Host ""

# Funcion auxiliar para esperar con verificacion
function Wait-ForResourceState {
    param(
        [string]$ResourceType,
        [scriptblock]$CheckCommand,
        [string]$DesiredState,
        [int]$MaxAttempts = 60,
        [int]$SleepSeconds = 10
    )
    
    $attempt = 0
    do {
        $attempt++
        Start-Sleep -Seconds $SleepSeconds
        
        try {
            $currentState = & $CheckCommand
            Write-Host "  [$attempt/$MaxAttempts] $ResourceType estado: $currentState" -ForegroundColor Gray
            
            if ($currentState -eq $DesiredState) {
                Write-Host "  $ResourceType listo!" -ForegroundColor Green
                return $true
            }
        }
        catch {
            Write-Host "  [$attempt/$MaxAttempts] Verificando..." -ForegroundColor Gray
        }
        
    } while ($attempt -lt $MaxAttempts)
    
    Write-Host "  TIMEOUT: $ResourceType no alcanzo el estado deseado" -ForegroundColor Red
    return $false
}

# ============================================
# FASE 1: CONFIGURAR VARIABLES
# ============================================
Write-Host "`n[1/15] Configurando variables de entorno..." -ForegroundColor Cyan

$env:AWS_REGION = "us-east-1"
$env:ACCOUNT_ID = (aws sts get-caller-identity --query Account --output text)

if (-not $env:ACCOUNT_ID) {
    Write-Host "ERROR: No se pudo obtener el Account ID. Verifica tus credenciales AWS." -ForegroundColor Red
    exit 1
}

$env:BUCKET_NAME = "datalake-blood-donations-$($env:ACCOUNT_ID)"
$env:STREAM_NAME = "blood-donations-stream"
$env:LAMBDA_NAME = "blood-donations-firehose-lambda"
$env:FIREHOSE_NAME = "blood-donations-delivery-stream"
$env:DATABASE = "blood_donations_db"

# Obtener Role ARN con verificacion
$env:ROLE_ARN = (aws iam get-role --role-name LabRole --query "Role.Arn" --output text 2>$null)

if (-not $env:ROLE_ARN) {
    Write-Host "ERROR: No se pudo obtener el LabRole ARN" -ForegroundColor Red
    exit 1
}

Write-Host "Variables configuradas:" -ForegroundColor Green
Write-Host "  Region: $env:AWS_REGION"
Write-Host "  Account ID: $env:ACCOUNT_ID"
Write-Host "  Bucket: $env:BUCKET_NAME"
Write-Host "  Role ARN: $env:ROLE_ARN"

# ============================================
# FASE 2: VERIFICAR ARCHIVOS NECESARIOS
# ============================================
Write-Host "`n[2/15] Verificando archivos necesarios..." -ForegroundColor Cyan

$requiredFiles = @(
    "blood_donations.json",
    "blood_firehose.zip",
    "blood_aggregation_daily.py",
    "blood_type_inventory.py"
)

$missingFiles = @()
foreach ($file in $requiredFiles) {
    if (-not (Test-Path $file)) {
        $missingFiles += $file
        Write-Host "  FALTA: $file" -ForegroundColor Red
    } else {
        Write-Host "  OK: $file" -ForegroundColor Green
    }
}

if ($missingFiles.Count -gt 0) {
    Write-Host "`nERROR: Faltan archivos necesarios. Ejecuta primero:" -ForegroundColor Red
    Write-Host "  python convert_blood_donations_to_json.py" -ForegroundColor Yellow
    Write-Host "  Y asegurate de tener blood_firehose.zip con lambda_function.py" -ForegroundColor Yellow
    exit 1
}

# ============================================
# FASE 3: CREAR KINESIS DATA STREAM
# ============================================
Write-Host "`n[3/15] Creando Kinesis Data Stream..." -ForegroundColor Cyan

aws kinesis create-stream --stream-name $env:STREAM_NAME --shard-count 1 2>$null

$streamReady = Wait-ForResourceState `
    -ResourceType "Kinesis Stream" `
    -CheckCommand { aws kinesis describe-stream --stream-name $env:STREAM_NAME --query "StreamDescription.StreamStatus" --output text 2>$null } `
    -DesiredState "ACTIVE" `
    -MaxAttempts 30 `
    -SleepSeconds 5

if (-not $streamReady) {
    Write-Host "ERROR: Kinesis Stream no se activo" -ForegroundColor Red
    exit 1
}

# ============================================
# FASE 4: CREAR BUCKET S3
# ============================================
Write-Host "`n[4/15] Creando bucket S3..." -ForegroundColor Cyan

aws s3 mb s3://$env:BUCKET_NAME 2>$null
Start-Sleep -Seconds 5

$bucketExists = aws s3 ls s3://$env:BUCKET_NAME 2>$null
if (-not $bucketExists -and $LASTEXITCODE -ne 0) {
    Write-Host "ERROR: No se pudo crear el bucket S3" -ForegroundColor Red
    exit 1
}

Write-Host "  Bucket creado exitosamente" -ForegroundColor Green

# Crear estructura de carpetas
Write-Host "  Creando estructura de carpetas..." -ForegroundColor Gray
$folders = @(
    "raw/",
    "raw/blood_donations/",
    "processed/",
    "processed/daily_by_country/",
    "processed/blood_type_inventory/",
    "scripts/",
    "config/",
    "athena-results/",
    "errors/",
    "logs/"
)

foreach ($folder in $folders) {
    aws s3api put-object --bucket $env:BUCKET_NAME --key $folder 2>$null
}

Write-Host "  Estructura de carpetas creada" -ForegroundColor Green

# ============================================
# FASE 5: CREAR FUNCION LAMBDA
# ============================================
Write-Host "`n[5/15] Creando funcion Lambda..." -ForegroundColor Cyan

aws lambda create-function `
    --function-name $env:LAMBDA_NAME `
    --runtime python3.12 `
    --role $env:ROLE_ARN `
    --handler lambda_function.lambda_handler `
    --zip-file fileb://blood_firehose.zip `
    --timeout 60 `
    --memory-size 128 2>$null

$lambdaReady = Wait-ForResourceState `
    -ResourceType "Lambda Function" `
    -CheckCommand { aws lambda get-function --function-name $env:LAMBDA_NAME --query "Configuration.State" --output text 2>$null } `
    -DesiredState "Active" `
    -MaxAttempts 20 `
    -SleepSeconds 3

if (-not $lambdaReady) {
    Write-Host "ERROR: Lambda no se activo" -ForegroundColor Red
    exit 1
}

# Obtener Lambda ARN con retry
$retries = 0
do {
    Start-Sleep -Seconds 2
    $env:LAMBDA_ARN = aws lambda get-function --function-name $env:LAMBDA_NAME --query "Configuration.FunctionArn" --output text 2>$null
    $retries++
} while (-not $env:LAMBDA_ARN -and $retries -lt 10)

if (-not $env:LAMBDA_ARN) {
    Write-Host "ERROR: No se pudo obtener Lambda ARN" -ForegroundColor Red
    exit 1
}

Write-Host "  Lambda ARN obtenido: $env:LAMBDA_ARN" -ForegroundColor Green

# ============================================
# FASE 6: CREAR CONFIGURACION FIREHOSE
# ============================================
Write-Host "`n[6/15] Creando configuracion de Firehose..." -ForegroundColor Cyan

$firehoseConfig = @"
{
  "BucketARN": "arn:aws:s3:::$($env:BUCKET_NAME)",
  "RoleARN": "$($env:ROLE_ARN)",
  "Prefix": "raw/blood_donations/country_code=!{partitionKeyFromLambda:country_code}/region=!{partitionKeyFromLambda:region}/processing_date=!{partitionKeyFromLambda:processing_date}/",
  "ErrorOutputPrefix": "errors/blood_donations/!{firehose:error-output-type}/",
  "BufferingHints": {
    "SizeInMBs": 64,
    "IntervalInSeconds": 60
  },
  "DynamicPartitioningConfiguration": {
    "Enabled": true,
    "RetryOptions": {
      "DurationInSeconds": 300
    }
  },
  "ProcessingConfiguration": {
    "Enabled": true,
    "Processors": [
      {
        "Type": "Lambda",
        "Parameters": [
          {
            "ParameterName": "LambdaArn",
            "ParameterValue": "$($env:LAMBDA_ARN)"
          },
          {
            "ParameterName": "BufferSizeInMBs",
            "ParameterValue": "1"
          },
          {
            "ParameterName": "BufferIntervalInSeconds",
            "ParameterValue": "60"
          }
        ]
      }
    ]
  }
}
"@

[System.IO.File]::WriteAllText("firehose-s3-config.json", $firehoseConfig, (New-Object System.Text.UTF8Encoding($false)))
Write-Host "  Configuracion guardada en firehose-s3-config.json" -ForegroundColor Green

# ============================================
# FASE 7: CREAR FIREHOSE DELIVERY STREAM
# ============================================
Write-Host "`n[7/15] Creando Firehose Delivery Stream..." -ForegroundColor Cyan

aws firehose create-delivery-stream `
    --delivery-stream-name $env:FIREHOSE_NAME `
    --delivery-stream-type KinesisStreamAsSource `
    --kinesis-stream-source-configuration "KinesisStreamARN=arn:aws:kinesis:$($env:AWS_REGION):$($env:ACCOUNT_ID):stream/$($env:STREAM_NAME),RoleARN=$($env:ROLE_ARN)" `
    --extended-s3-destination-configuration file://firehose-s3-config.json 2>$null

$firehoseReady = Wait-ForResourceState `
    -ResourceType "Firehose" `
    -CheckCommand { aws firehose describe-delivery-stream --delivery-stream-name $env:FIREHOSE_NAME --query "DeliveryStreamDescription.DeliveryStreamStatus" --output text 2>$null } `
    -DesiredState "ACTIVE" `
    -MaxAttempts 30 `
    -SleepSeconds 5

if (-not $firehoseReady) {
    Write-Host "ERROR: Firehose no se activo" -ForegroundColor Red
    exit 1
}

# ============================================
# FASE 8: CREAR BASE DE DATOS GLUE
# ============================================
Write-Host "`n[8/15] Creando base de datos Glue..." -ForegroundColor Cyan

$bloodDb = @"
{
  "Name": "$($env:DATABASE)",
  "Description": "Database for blood donations analytics"
}
"@

[System.IO.File]::WriteAllText("blood-db.json", $bloodDb, (New-Object System.Text.UTF8Encoding($false)))

aws glue create-database --database-input file://blood-db.json 2>$null
Start-Sleep -Seconds 5

$dbExists = aws glue get-database --name $env:DATABASE --query "Database.Name" --output text 2>$null
if ($dbExists -ne $env:DATABASE) {
    Write-Host "ERROR: No se pudo crear la base de datos" -ForegroundColor Red
    exit 1
}

Write-Host "  Base de datos creada: $env:DATABASE" -ForegroundColor Green

# ============================================
# FASE 9: ENVIAR DATOS A KINESIS
# ============================================
Write-Host "`n[9/15] Enviando datos a Kinesis..." -ForegroundColor Cyan
Write-Host "  NOTA: Este proceso puede tardar 15-20 minutos para 10,000 registros" -ForegroundColor Yellow

$kinesisProcess = Start-Process -FilePath "python" -ArgumentList "kinesis_blood_donations.py" -NoNewWindow -PassThru

$timeout = 1200 # 20 minutos
$elapsed = 0
while (-not $kinesisProcess.HasExited -and $elapsed -lt $timeout) {
    Start-Sleep -Seconds 30
    $elapsed += 30
    Write-Host "  Transcurridos $elapsed segundos..." -ForegroundColor Gray
}

if (-not $kinesisProcess.HasExited) {
    Write-Host "  TIMEOUT: Script de Kinesis excedio el tiempo limite" -ForegroundColor Yellow
    $kinesisProcess.Kill()
}

Write-Host "  Script de Kinesis completado" -ForegroundColor Green
Write-Host "  Esperando 90 segundos para que Firehose procese los datos..." -ForegroundColor Yellow
Start-Sleep -Seconds 90

# Verificar datos en S3
$s3Files = aws s3 ls s3://$env:BUCKET_NAME/raw/blood_donations/ --recursive 2>$null
if (-not $s3Files) {
    Write-Host "  ADVERTENCIA: No se encontraron datos en S3. Verificar errores..." -ForegroundColor Yellow
    aws s3 ls s3://$env:BUCKET_NAME/errors/ --recursive
} else {
    $fileCount = ($s3Files | Measure-Object -Line).Lines
    Write-Host "  Datos en S3: $fileCount archivos encontrados" -ForegroundColor Green
}

# ============================================
# FASE 10: CREAR Y EJECUTAR CRAWLER RAW
# ============================================
Write-Host "`n[10/15] Creando y ejecutando Crawler para datos RAW..." -ForegroundColor Cyan

$targets = @"
{
  "S3Targets": [
    {
      "Path": "s3://$($env:BUCKET_NAME)/raw/blood_donations/"
    }
  ]
}
"@

[System.IO.File]::WriteAllText("targets.json", $targets, (New-Object System.Text.UTF8Encoding($false)))

aws glue create-crawler `
    --name "blood-donations-crawler" `
    --role $env:ROLE_ARN `
    --database-name $env:DATABASE `
    --targets file://targets.json `
    --description "Crawler for raw blood donations data" 2>$null

Start-Sleep -Seconds 5
aws glue start-crawler --name blood-donations-crawler 2>$null

$crawlerReady = Wait-ForResourceState `
    -ResourceType "Crawler" `
    -CheckCommand { aws glue get-crawler --name blood-donations-crawler --query "Crawler.State" --output text 2>$null } `
    -DesiredState "READY" `
    -MaxAttempts 60 `
    -SleepSeconds 10

if (-not $crawlerReady) {
    Write-Host "  ADVERTENCIA: Crawler tardo mas de lo esperado" -ForegroundColor Yellow
}

# Verificar que se creo la tabla con retry
Start-Sleep -Seconds 5
$tables = aws glue get-tables --database-name $env:DATABASE --query "TableList[].Name" --output text 2>$null
$tableArray = $tables -split "`t"

if ($tableArray.Count -eq 0) {
    Write-Host "  ERROR: El crawler no creo ninguna tabla" -ForegroundColor Red
    Write-Host "  Verifica que haya datos en S3" -ForegroundColor Yellow
    exit 1
}

$env:TABLE = $tableArray[0]
Write-Host "  Tabla creada: $env:TABLE" -ForegroundColor Green

# ============================================
# FASE 11: COPIAR SCRIPTS A S3
# ============================================
Write-Host "`n[11/15] Copiando scripts de Glue a S3..." -ForegroundColor Cyan

aws s3 cp blood_aggregation_daily.py s3://$env:BUCKET_NAME/scripts/ 2>$null
aws s3 cp blood_type_inventory.py s3://$env:BUCKET_NAME/scripts/ 2>$null

Start-Sleep -Seconds 3

$scriptsInS3 = aws s3 ls s3://$env:BUCKET_NAME/scripts/ 2>$null
if ($scriptsInS3 -like "*blood_aggregation_daily.py*" -and $scriptsInS3 -like "*blood_type_inventory.py*") {
    Write-Host "  Scripts copiados exitosamente" -ForegroundColor Green
} else {
    Write-Host "  ERROR: Scripts no se copiaron correctamente" -ForegroundColor Red
    exit 1
}

# ============================================
# FASE 12: CREAR JOBS DE GLUE
# ============================================
Write-Host "`n[12/15] Creando Jobs de Glue..." -ForegroundColor Cyan

# Job 1: Agregacion Diaria
Write-Host "  Creando job: blood-donations-daily-by-country..." -ForegroundColor Gray

$jobDaily = @"
{
  "Name": "blood-donations-daily-by-country",
  "Role": "$($env:ROLE_ARN)",
  "Command": {
    "Name": "glueetl",
    "ScriptLocation": "s3://$($env:BUCKET_NAME)/scripts/blood_aggregation_daily.py",
    "PythonVersion": "3"
  },
  "DefaultArguments": {
    "--database": "$($env:DATABASE)",
    "--table": "$($env:TABLE)",
    "--output_path": "s3://$($env:BUCKET_NAME)/processed/daily_by_country/",
    "--enable-continuous-cloudwatch-log": "true",
    "--spark-event-logs-path": "s3://$($env:BUCKET_NAME)/logs/"
  },
  "GlueVersion": "4.0",
  "NumberOfWorkers": 2,
  "WorkerType": "G.1X"
}
"@

[System.IO.File]::WriteAllText("job-daily.json", $jobDaily, (New-Object System.Text.UTF8Encoding($false)))
aws glue create-job --cli-input-json file://job-daily.json 2>$null

# Job 2: Inventario
Write-Host "  Creando job: blood-type-inventory..." -ForegroundColor Gray

$jobInventory = @"
{
  "Name": "blood-type-inventory",
  "Role": "$($env:ROLE_ARN)",
  "Command": {
    "Name": "glueetl",
    "ScriptLocation": "s3://$($env:BUCKET_NAME)/scripts/blood_type_inventory.py",
    "PythonVersion": "3"
  },
  "DefaultArguments": {
    "--database": "$($env:DATABASE)",
    "--table": "$($env:TABLE)",
    "--output_path": "s3://$($env:BUCKET_NAME)/processed/blood_type_inventory/",
    "--enable-continuous-cloudwatch-log": "true",
    "--spark-event-logs-path": "s3://$($env:BUCKET_NAME)/logs/"
  },
  "GlueVersion": "4.0",
  "NumberOfWorkers": 2,
  "WorkerType": "G.1X"
}
"@

[System.IO.File]::WriteAllText("job-inventory.json", $jobInventory, (New-Object System.Text.UTF8Encoding($false)))
aws glue create-job --cli-input-json file://job-inventory.json 2>$null

Start-Sleep -Seconds 5

$jobs = aws glue get-jobs --query "Jobs[?Name=='blood-donations-daily-by-country' || Name=='blood-type-inventory'].Name" --output text 2>$null
if ($jobs -like "*blood-donations-daily-by-country*" -and $jobs -like "*blood-type-inventory*") {
    Write-Host "  Ambos jobs creados exitosamente" -ForegroundColor Green
} else {
    Write-Host "  ERROR: Jobs no se crearon correctamente" -ForegroundColor Red
    exit 1
}

# ============================================
# FASE 13: EJECUTAR JOBS DE GLUE
# ============================================
Write-Host "`n[13/15] Ejecutando Jobs de Glue..." -ForegroundColor Cyan
Write-Host "  NOTA: Cada job puede tardar 3-5 minutos" -ForegroundColor Yellow

# Ejecutar Job 1
Write-Host "  Ejecutando: blood-donations-daily-by-country..." -ForegroundColor Gray
$runId1 = (aws glue start-job-run --job-name blood-donations-daily-by-country 2>$null | ConvertFrom-Json).JobRunId

if ($runId1) {
    $job1Ready = Wait-ForResourceState `
        -ResourceType "Job Daily" `
        -CheckCommand { aws glue get-job-run --job-name blood-donations-daily-by-country --run-id $runId1 --query "JobRun.JobRunState" --output text 2>$null } `
        -DesiredState "SUCCEEDED" `
        -MaxAttempts 60 `
        -SleepSeconds 10
    
    if (-not $job1Ready) {
        Write-Host "  ADVERTENCIA: Job daily no completo exitosamente" -ForegroundColor Yellow
    }
}

# Ejecutar Job 2
Write-Host "  Ejecutando: blood-type-inventory..." -ForegroundColor Gray
$runId2 = (aws glue start-job-run --job-name blood-type-inventory 2>$null | ConvertFrom-Json).JobRunId

if ($runId2) {
    $job2Ready = Wait-ForResourceState `
        -ResourceType "Job Inventory" `
        -CheckCommand { aws glue get-job-run --job-name blood-type-inventory --run-id $runId2 --query "JobRun.JobRunState" --output text 2>$null } `
        -DesiredState "SUCCEEDED" `
        -MaxAttempts 60 `
        -SleepSeconds 10
    
    if (-not $job2Ready) {
        Write-Host "  ADVERTENCIA: Job inventory no completo exitosamente" -ForegroundColor Yellow
    }
}

# ============================================
# FASE 14: CREAR CRAWLERS PARA DATOS PROCESADOS
# ============================================
Write-Host "`n[14/15] Creando crawlers para datos procesados..." -ForegroundColor Cyan

# Crawler para daily
Write-Host "  Creando: blood-donations-daily-crawler..." -ForegroundColor Gray

$targetsDaily = @"
{
  "S3Targets": [
    {
      "Path": "s3://$($env:BUCKET_NAME)/processed/daily_by_country/"
    }
  ]
}
"@

[System.IO.File]::WriteAllText("targets-daily.json", $targetsDaily, (New-Object System.Text.UTF8Encoding($false)))

aws glue create-crawler `
    --name "blood-donations-daily-crawler" `
    --role $env:ROLE_ARN `
    --database-name $env:DATABASE `
    --targets file://targets-daily.json 2>$null

Start-Sleep -Seconds 3
aws glue start-crawler --name blood-donations-daily-crawler 2>$null

# Crawler para inventory
Write-Host "  Creando: blood-type-inventory-crawler..." -ForegroundColor Gray

$targetsInventory = @"
{
  "S3Targets": [
    {
      "Path": "s3://$($env:BUCKET_NAME)/processed/blood_type_inventory/"
    }
  ]
}
"@

[System.IO.File]::WriteAllText("targets-inventory.json", $targetsInventory, (New-Object System.Text.UTF8Encoding($false)))

aws glue create-crawler `
    --name "blood-type-inventory-crawler" `
    --role $env:ROLE_ARN `
    --database-name $env:DATABASE `
    --targets file://targets-inventory.json 2>$null

Start-Sleep -Seconds 3
aws glue start-crawler --name blood-type-inventory-crawler 2>$null

# Esperar a que ambos terminen
Write-Host "  Esperando a que los crawlers completen..." -ForegroundColor Yellow

$maxAttempts = 60
$attempt = 0
do {
    $attempt++
    Start-Sleep -Seconds 10
    
    $state1 = aws glue get-crawler --name blood-donations-daily-crawler --query "Crawler.State" --output text 2>$null
    $state2 = aws glue get-crawler --name blood-type-inventory-crawler --query "Crawler.State" --output text 2>$null
    
    Write-Host "  [$attempt/$maxAttempts] Daily: $state1 | Inventory: $state2" -ForegroundColor Gray
    
} while (($state1 -eq "RUNNING" -or $state2 -eq "RUNNING") -and $attempt -lt $maxAttempts)

Write-Host "  Crawlers de datos procesados completados" -ForegroundColor Green

# ============================================
# FASE 15: VERIFICACION FINAL
# ============================================
Write-Host "`n[15/15] Verificacion final del pipeline..." -ForegroundColor Cyan

$allTables = aws glue get-tables --database-name $env:DATABASE --query "TableList[].Name" --output text 2>$null
$tableCount = ($allTables -split "`t").Count

Write-Host "`n=== RESUMEN FINAL ===" -ForegroundColor Green
Write-Host "Kinesis Stream: $env:STREAM_NAME" -ForegroundColor White
Write-Host "Bucket S3: $env:BUCKET_NAME" -ForegroundColor White
Write-Host "Lambda: $env:LAMBDA_NAME" -ForegroundColor White
Write-Host "Firehose: $env:FIREHOSE_NAME" -ForegroundColor White
Write-Host "Base de datos: $env:DATABASE" -ForegroundColor White
Write-Host "Tablas creadas: $tableCount" -ForegroundColor White

Write-Host "`nTablas en el catalogo:" -ForegroundColor Cyan
foreach ($table in ($allTables -split "`t")) {
    Write-Host "  - $table" -ForegroundColor White
}

Write-Host "`n=== PIPELINE CONFIGURADO EXITOSAMENTE ===" -ForegroundColor Green
Write-Host "`nProximos pasos:" -ForegroundColor Yellow
Write-Host "1. Ir a Athena y configurar Query Result Location: s3://$env:BUCKET_NAME/athena-results/"
Write-Host "2. Ejecutar consultas SQL sobre las tablas creadas"
Write-Host "3. Para limpiar todo: .\cleanup-blood-donations.ps1"

Write-Host "`nArchivos JSON generados:" -ForegroundColor Cyan
Write-Host "  - firehose-s3-config.json"
Write-Host "  - blood-db.json"
Write-Host "  - targets.json"
Write-Host "  - targets-daily.json"
Write-Host "  - targets-inventory.json"
Write-Host "  - job-daily.json"
Write-Host "  - job-inventory.json"
