# ============================================
# Script de Limpieza del Pipeline de Blood Donations
# ============================================

Write-Host "=== Iniciando limpieza del pipeline de donaciones de sangre ===" -ForegroundColor Red
Write-Host "ADVERTENCIA: Este script eliminara todos los recursos de AWS creados" -ForegroundColor Yellow
$confirmation = Read-Host "Estas seguro de continuar? (S/N)"

if ($confirmation -ne 'S' -and $confirmation -ne 's') {
    Write-Host "Operacion cancelada" -ForegroundColor Yellow
    exit 0
}

# Configurar variables de entorno
$env:ACCOUNT_ID = (aws sts get-caller-identity --query Account --output text)
$env:BUCKET_NAME = "datalake-blood-donations-$($env:ACCOUNT_ID)"

# 1. Detener y eliminar Jobs de Glue
Write-Host "`n[1/9] Eliminando Jobs de Glue..." -ForegroundColor Cyan

try {
    Write-Host "  - Eliminando job blood-donations-daily-by-country..."
    aws glue delete-job --job-name blood-donations-daily-by-country 2>$null
    Start-Sleep -Seconds 3
} catch {
    Write-Host "    Job daily no existe o ya fue eliminado" -ForegroundColor Gray
}

try {
    Write-Host "  - Eliminando job blood-type-inventory..."
    aws glue delete-job --job-name blood-type-inventory 2>$null
    Start-Sleep -Seconds 3
} catch {
    Write-Host "    Job inventory no existe o ya fue eliminado" -ForegroundColor Gray
}

# 2. Detener y eliminar Crawlers
Write-Host "`n[2/9] Deteniendo y eliminando Crawlers..." -ForegroundColor Cyan

# Crawler de datos RAW
try {
    $crawlerState = aws glue get-crawler --name blood-donations-crawler --query "Crawler.State" --output text 2>$null
    if ($crawlerState -eq "RUNNING") {
        Write-Host "  - Deteniendo crawler blood-donations-crawler..."
        aws glue stop-crawler --name blood-donations-crawler
        Start-Sleep -Seconds 15
    }
    Write-Host "  - Eliminando crawler blood-donations-crawler..."
    aws glue delete-crawler --name blood-donations-crawler
    Start-Sleep -Seconds 3
} catch {
    Write-Host "    Crawler blood-donations-crawler no existe o ya fue eliminado" -ForegroundColor Gray
}

# Crawler de datos procesados - Daily
try {
    $crawlerState = aws glue get-crawler --name blood-donations-daily-crawler --query "Crawler.State" --output text 2>$null
    if ($crawlerState -eq "RUNNING") {
        Write-Host "  - Deteniendo crawler blood-donations-daily-crawler..."
        aws glue stop-crawler --name blood-donations-daily-crawler
        Start-Sleep -Seconds 15
    }
    Write-Host "  - Eliminando crawler blood-donations-daily-crawler..."
    aws glue delete-crawler --name blood-donations-daily-crawler
    Start-Sleep -Seconds 3
} catch {
    Write-Host "    Crawler blood-donations-daily-crawler no existe o ya fue eliminado" -ForegroundColor Gray
}

# Crawler de datos procesados - Inventory
try {
    $crawlerState = aws glue get-crawler --name blood-type-inventory-crawler --query "Crawler.State" --output text 2>$null
    if ($crawlerState -eq "RUNNING") {
        Write-Host "  - Deteniendo crawler blood-type-inventory-crawler..."
        aws glue stop-crawler --name blood-type-inventory-crawler
        Start-Sleep -Seconds 15
    }
    Write-Host "  - Eliminando crawler blood-type-inventory-crawler..."
    aws glue delete-crawler --name blood-type-inventory-crawler
    Start-Sleep -Seconds 3
} catch {
    Write-Host "    Crawler blood-type-inventory-crawler no existe o ya fue eliminado" -ForegroundColor Gray
}

# 3. Eliminar tablas del catalogo de Glue
Write-Host "`n[3/9] Eliminando tablas del catalogo de Glue..." -ForegroundColor Cyan

# Listar y eliminar todas las tablas de la base de datos
try {
    $tables = aws glue get-tables --database-name blood_donations_db --query "TableList[].Name" --output text 2>$null
    if ($tables) {
        $tableArray = $tables -split "`t"
        foreach ($table in $tableArray) {
            Write-Host "  - Eliminando tabla $table..."
            aws glue delete-table --database-name blood_donations_db --name $table 2>$null
            Start-Sleep -Seconds 2
        }
    }
} catch {
    Write-Host "  No se encontraron tablas o ya fueron eliminadas" -ForegroundColor Gray
}

# 4. Eliminar base de datos de Glue
Write-Host "`n[4/9] Eliminando base de datos de Glue..." -ForegroundColor Cyan
try {
    aws glue delete-database --name blood_donations_db
    Start-Sleep -Seconds 3
} catch {
    Write-Host "  Base de datos no existe o ya fue eliminada" -ForegroundColor Gray
}

# 5. Eliminar Firehose Delivery Stream
Write-Host "`n[5/9] Eliminando Firehose Delivery Stream..." -ForegroundColor Cyan
try {
    aws firehose delete-delivery-stream --delivery-stream-name blood-donations-delivery-stream
    Write-Host "  - Esperando a que Firehose se elimine..." -ForegroundColor Yellow
    Start-Sleep -Seconds 30
} catch {
    Write-Host "  Firehose no existe o ya fue eliminado" -ForegroundColor Gray
}

# 6. Eliminar funcion Lambda
Write-Host "`n[6/9] Eliminando funcion Lambda..." -ForegroundColor Cyan
try {
    aws lambda delete-function --function-name blood-donations-firehose-lambda
    Start-Sleep -Seconds 5
} catch {
    Write-Host "  Lambda no existe o ya fue eliminada" -ForegroundColor Gray
}

# 7. Eliminar Kinesis Data Stream
Write-Host "`n[7/9] Eliminando Kinesis Data Stream..." -ForegroundColor Cyan
try {
    aws kinesis delete-stream --stream-name blood-donations-stream
    Write-Host "  - Esperando a que el stream se elimine..." -ForegroundColor Yellow
    Start-Sleep -Seconds 30
} catch {
    Write-Host "  Kinesis stream no existe o ya fue eliminado" -ForegroundColor Gray
}

# 8. Vaciar y eliminar bucket S3
Write-Host "`n[8/9] Vaciando y eliminando bucket S3..." -ForegroundColor Cyan
try {
    Write-Host "  - Vaciando bucket (esto puede tardar varios minutos)..." -ForegroundColor Yellow
    aws s3 rm s3://$env:BUCKET_NAME --recursive
    Start-Sleep -Seconds 10
    
    Write-Host "  - Eliminando bucket..."
    aws s3api delete-bucket --bucket $env:BUCKET_NAME
    Start-Sleep -Seconds 5
} catch {
    Write-Host "  Bucket no existe o ya fue eliminado" -ForegroundColor Gray
}

# 9. Eliminar archivos JSON y generados locales
Write-Host "`n[9/9] Eliminando archivos de configuracion y datos generados..." -ForegroundColor Cyan

$filesToDelete = @(
    "firehose-s3-config.json",
    "blood-db.json",
    "targets.json",
    "targets-daily.json",
    "targets-inventory.json",
    "job-daily.json",
    "job-daily-fixed.json",
    "job-inventory.json",
    "job-inventory-fixed.json",
    "table-definition.json",
    "blood_donations.json"
)

foreach ($file in $filesToDelete) {
    if (Test-Path $file) {
        Write-Host "  - Eliminando $file..."
        Remove-Item $file -Force
    } else {
        Write-Host "  - $file no existe" -ForegroundColor Gray
    }
}

Write-Host "`n=== Limpieza completada ===" -ForegroundColor Green
Write-Host "`nRecursos eliminados:" -ForegroundColor Cyan
Write-Host "  - Jobs de Glue (daily-by-country y blood-type-inventory)"
Write-Host "  - Crawlers de Glue:"
Write-Host "    * blood-donations-crawler (datos RAW)"
Write-Host "    * blood-donations-daily-crawler (agregacion diaria)"
Write-Host "    * blood-type-inventory-crawler (inventario)"
Write-Host "  - Tablas del catalogo de Glue:"
Write-Host "    * blood_donations (RAW)"
Write-Host "    * daily_by_country (procesada)"
Write-Host "    * blood_type_inventory (procesada)"
Write-Host "  - Base de datos de Glue (blood_donations_db)"
Write-Host "  - Firehose Delivery Stream (blood-donations-delivery-stream)"
Write-Host "  - Funcion Lambda (blood-donations-firehose-lambda)"
Write-Host "  - Kinesis Data Stream (blood-donations-stream)"
Write-Host "  - Bucket S3 y todo su contenido:"
Write-Host "    * raw/ (datos originales)"
Write-Host "    * processed/ (datos agregados)"
Write-Host "    * scripts/ (scripts de Glue)"
Write-Host "    * athena-results/ (resultados de queries)"
Write-Host "    * errors/ (errores de Firehose)"
Write-Host "    * logs/ (logs de Glue jobs)"
Write-Host "  - Archivos JSON de configuracion locales"
Write-Host "  - Archivo de datos generado (blood_donations.json)"

Write-Host "`nNOTA: Algunos recursos pueden tardar unos minutos en eliminarse completamente del sistema" -ForegroundColor Yellow
Write-Host "Verifica en la consola de AWS que todo se haya eliminado correctamente para evitar cobros" -ForegroundColor Yellow
