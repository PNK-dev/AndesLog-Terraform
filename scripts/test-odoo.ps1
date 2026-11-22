#requires -Version 5.1
<#
.SYNOPSIS
  Prueba Odoo Community y PostgreSQL en contenedores efímeros locales.
  No consulta ni modifica AWS, Azure, Terraform ni los datos de otros contenedores.
#>
param([string]$OdooImage = 'odoo:19.0-20261015', [string]$PostgresImage = 'postgres:16-alpine')

$ErrorActionPreference = 'Stop'
$prefix = 'andeslog-odoo-test-' + [guid]::NewGuid().ToString('N').Substring(0, 10)
$network = $prefix
$dbContainer = "$prefix-db"
$appContainer = "$prefix-app"
$volume = "$prefix-data"
$tempDir = Join-Path ([IO.Path]::GetTempPath()) $prefix
$utf8 = New-Object System.Text.UTF8Encoding($false)

function Invoke-Docker([string[]]$Arguments) {
    & docker @Arguments
    if ($LASTEXITCODE -ne 0) { throw "docker $($Arguments -join ' ') falló con código $LASTEXITCODE." }
}
function RandomSecret {
    $bytes = New-Object byte[] 32
    $rng = [Security.Cryptography.RandomNumberGenerator]::Create()
    try { $rng.GetBytes($bytes) } finally { $rng.Dispose() }
    return [Convert]::ToBase64String($bytes).TrimEnd('=').Replace('+', '-').Replace('/', '_')
}

try {
    Invoke-Docker @('info', '--format', '{{.ServerVersion}}')
    if ($OdooImage -notmatch '^odoo:19\.0-[0-9]{8}$') { throw 'OdooImage debe ser un tag oficial de Odoo 19 con fecha.' }
    Invoke-Docker @('pull', '--platform', 'linux/amd64', $OdooImage)
    Invoke-Docker @('pull', $PostgresImage)
    $imageJson = (& docker image inspect $OdooImage | Out-String) | ConvertFrom-Json
    $digests = @($imageJson[0].RepoDigests | Where-Object { $_ -match '^odoo@sha256:[a-f0-9]{64}$' })
    if (-not $digests) { throw 'La imagen Odoo no devolvió un digest SHA-256 verificable.' }

    New-Item -ItemType Directory -Path $tempDir -Force | Out-Null
    $dbPassword = RandomSecret
    $masterPassword = RandomSecret
    $adminPassword = RandomSecret
    $adminLogin = 'andeslog.admin'
    $configPath = Join-Path $tempDir 'odoo.conf'
    $config = @"
[options]
admin_passwd = $masterPassword
db_host = $dbContainer
db_port = 5432
db_user = andeslog_app
db_password = $dbPassword
db_name = andeslog_odoo
dbfilter = ^andeslog_odoo$
list_db = False
proxy_mode = True
without_demo = all
workers = 0
data_dir = /var/lib/odoo
"@
    [IO.File]::WriteAllText($configPath, $config + [Environment]::NewLine, $utf8)

    Invoke-Docker @('network', 'create', $network) | Out-Null
    Invoke-Docker @('volume', 'create', $volume) | Out-Null
    Invoke-Docker @('run', '--detach', '--name', $dbContainer, '--network', $network,
        '--env', 'POSTGRES_USER=postgres', '--env', "POSTGRES_PASSWORD=$dbPassword",
        '--env', 'POSTGRES_DB=postgres', $PostgresImage) | Out-Null
    $databaseReady = $false
    for ($attempt = 0; $attempt -lt 60; $attempt++) {
        & docker exec $dbContainer pg_isready -U postgres *> $null
        if ($LASTEXITCODE -eq 0) { $databaseReady = $true; break }
        Start-Sleep -Seconds 2
    }
    if (-not $databaseReady) { throw 'PostgreSQL local no quedó listo.' }

    $createRole = "CREATE ROLE andeslog_app LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE PASSWORD '$dbPassword'"
    Invoke-Docker @('exec', $dbContainer, 'psql', '-U', 'postgres', '-d', 'postgres', '-v', 'ON_ERROR_STOP=1', '-c', $createRole) | Out-Null
    Invoke-Docker @('exec', $dbContainer, 'psql', '-U', 'postgres', '-d', 'postgres', '-v', 'ON_ERROR_STOP=1', '-c', "CREATE DATABASE andeslog_odoo OWNER andeslog_app ENCODING 'UTF8' TEMPLATE template0") | Out-Null

    $configMount = "type=bind,source=$configPath,target=/etc/odoo/odoo.conf,readonly"
    $dataMount = "type=volume,source=$volume,target=/var/lib/odoo"
    Write-Host 'Inicializando Odoo (base, Inventario, Ventas, Compras y Flota)...'
    Invoke-Docker @('run', '--rm', '--network', $network, '--mount', $configMount, '--mount', $dataMount,
        $OdooImage, '--config=/etc/odoo/odoo.conf', '--stop-after-init',
        '--init=base,stock,sale_management,purchase,fleet', '--load-language=es_PE')

    $adminScript = Join-Path $tempDir 'set-admin-password.py'
    $python = @"
admin = env.ref('base.user_admin')
admin.write({'login': '$adminLogin', 'password': '$adminPassword'})
env.cr.commit()
"@
    [IO.File]::WriteAllText($adminScript, $python + [Environment]::NewLine, $utf8)
    $adminMount = "type=bind,source=$adminScript,target=/tmp/set-admin-password.py,readonly"
    Invoke-Docker @('run', '--rm', '--network', $network, '--mount', $configMount, '--mount', $dataMount,
        '--mount', $adminMount, '--entrypoint', '/bin/bash', $OdooImage, '-lc',
        'odoo shell --config=/etc/odoo/odoo.conf --database=andeslog_odoo < /tmp/set-admin-password.py')

    $listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0)
    $listener.Start(); $port = $listener.LocalEndpoint.Port; $listener.Stop()
    Invoke-Docker @('run', '--detach', '--name', $appContainer, '--network', $network,
        '--publish', ('127.0.0.1:' + $port + ':8069'), '--mount', $configMount, '--mount', $dataMount,
        $OdooImage, '--config=/etc/odoo/odoo.conf', '--http-interface=0.0.0.0') | Out-Null

    $baseUrl = 'http://127.0.0.1:' + $port
    $healthy = $false
    for ($attempt = 0; $attempt -lt 60; $attempt++) {
        try {
            $response = Invoke-WebRequest -Uri "$baseUrl/web/health?db_server_status=true" -TimeoutSec 5
            if ($response.StatusCode -eq 200) { $healthy = $true; break }
        } catch { }
        Start-Sleep -Seconds 5
    }
    if (-not $healthy) {
        & docker logs $appContainer
        throw 'Odoo no respondió 200 en /web/health?db_server_status=true.'
    }
    $authBody = @{
        jsonrpc = '2.0'; method = 'call'; id = 1
        params = @{ db = 'andeslog_odoo'; login = $adminLogin; password = $adminPassword }
    } | ConvertTo-Json -Depth 5 -Compress
    $authResponse = Invoke-RestMethod -Method Post -Uri "$baseUrl/web/session/authenticate" -ContentType 'application/json' -Body $authBody -TimeoutSec 15
    if (-not $authResponse.result.uid) { throw 'La cuenta inicial personalizada no pudo iniciar sesión.' }
    try {
        $managerResponse = Invoke-WebRequest -Uri "$baseUrl/web/database/manager" -TimeoutSec 10
        $managerStatus = [int]$managerResponse.StatusCode
    } catch {
        if ($_.Exception.Response) { $managerStatus = [int]$_.Exception.Response.StatusCode } else { throw }
    }
    if ($managerStatus -ne 403 -and $managerStatus -ne 404) { throw "El gestor de bases sigue accesible: HTTP $managerStatus." }

    $query = "SELECT count(*) FROM ir_module_module WHERE name IN ('base','stock','sale_management','purchase','fleet') AND state='installed'"
    $moduleCount = (& docker exec $dbContainer psql -U postgres -d andeslog_odoo -tAc $query | Out-String).Trim()
    if ($LASTEXITCODE -ne 0 -or $moduleCount -ne '5') { throw "No están instalados todos los módulos requeridos (resultado: $moduleCount)." }

    Write-Host "OK: Odoo Community responde en $baseUrl/web/login."
    Write-Host 'OK: PostgreSQL alcanzable; Inventario, Ventas, Compras y Flota instalados.'
    Write-Host 'OK: login administrativo personalizado; listado y gestor público de bases deshabilitados.'
    Write-Host "Odoo image digest: $($digests[0])"
} finally {
    & docker rm --force $appContainer $dbContainer 2>$null | Out-Null
    & docker network rm $network 2>$null | Out-Null
    & docker volume rm $volume 2>$null | Out-Null
    if (Test-Path -LiteralPath $tempDir) {
        $resolvedTempDir = [IO.Path]::GetFullPath($tempDir)
        $tempRootPath = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\') + '\'
        if ($resolvedTempDir.StartsWith($tempRootPath, [StringComparison]::OrdinalIgnoreCase) -and
            (Split-Path $resolvedTempDir -Leaf) -like 'andeslog-odoo-test-*') {
            Remove-Item -LiteralPath $resolvedTempDir -Recurse -Force
        }
    }
}
