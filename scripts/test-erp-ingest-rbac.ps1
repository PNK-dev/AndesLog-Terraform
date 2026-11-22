#requires -Version 5.1
<# Prueba HMAC e idempotencia de la Function con un único evento sintético. #>
param([switch]$Execute)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if (-not $Execute) { throw 'Indica -Execute para registrar un evento sintético en Azure Blob.' }
if (-not $env:TF_CLOUD_ORGANIZATION) { $env:TF_CLOUD_ORGANIZATION = 'AndesLog' }
$azureRoot = Join-Path (Split-Path -Parent $PSScriptRoot) 'environments\lab\azure'
$url = (& terraform "-chdir=$azureRoot" output -raw erp_event_ingest_url | Out-String).Trim()
if ($LASTEXITCODE -ne 0 -or $url -cne 'https://andesloglab-erp-13fdbba3.azurewebsites.net/api/erp/events') { throw 'La URL de la Function no coincide con el laboratorio esperado.' }
$secret = (& terraform "-chdir=$azureRoot" output -raw erp_event_hmac_secret | Out-String).Trim()
if ($LASTEXITCODE -ne 0 -or $secret.Length -lt 32) { throw 'No se pudo obtener el secreto de prueba en memoria.' }
Add-Type -AssemblyName System.Net.Http
$client = New-Object System.Net.Http.HttpClient
$client.Timeout = [TimeSpan]::FromSeconds(30)
$eventId = [guid]::NewGuid().ToString()

function Send-Event([string]$Body, [bool]$Signed) {
    $bytes = [Text.Encoding]::UTF8.GetBytes($Body)
    $request = New-Object System.Net.Http.HttpRequestMessage([Net.Http.HttpMethod]::Post, $url)
    try {
        $request.Content = New-Object System.Net.Http.ByteArrayContent(,$bytes)
        $request.Content.Headers.ContentType = [System.Net.Http.Headers.MediaTypeHeaderValue]::Parse('application/json')
        if ($Signed) {
            $mac = New-Object System.Security.Cryptography.HMACSHA256(,[Text.Encoding]::UTF8.GetBytes($secret))
            try { $signature = 'sha256=' + (($mac.ComputeHash($bytes) | ForEach-Object { $_.ToString('x2') }) -join '') }
            finally { $mac.Dispose() }
            $request.Headers.Add('X-AndesLog-Signature', $signature)
        }
        $response = $client.SendAsync($request).GetAwaiter().GetResult()
        try { return [int]$response.StatusCode } finally { $response.Dispose() }
    } finally { $request.Dispose() }
}

try {
    $event = [ordered]@{ id = $eventId; event_type = 'erp.integration.rbac_test'; aggregate_type = 'integration_test'; aggregate_id = $eventId; source = 'andeslog-erp'; payload = @{ purpose = 'rbac_verification' } }
    $body = $event | ConvertTo-Json -Depth 8 -Compress
    $ready = $false
    for ($i = 0; $i -lt 18; $i++) {
        try { $code = Send-Event $body $false; if ($code -eq 401) { $ready = $true; break } } catch { }
        Start-Sleep -Seconds 10
    }
    if (-not $ready) { throw 'La Function no confirmó el rechazo de una solicitud sin firma.' }
    $stored = $false
    for ($i = 0; $i -lt 18; $i++) {
        try { $code = Send-Event $body $true; if ($code -eq 202 -or $code -eq 200) { $stored = $true; break } } catch { }
        Start-Sleep -Seconds 10
    }
    if (-not $stored) { throw 'No se pudo almacenar el evento con la identidad y el rol configurados.' }
    if ((Send-Event $body $true) -ne 200) { throw 'La repetición del evento no fue reconocida como duplicado.' }
    $event.payload = @{ purpose = 'changed_payload' }
    $conflict = $event | ConvertTo-Json -Depth 8 -Compress
    if ((Send-Event $conflict $true) -ne 409) { throw 'El evento alterado con el mismo ID no fue rechazado.' }
    Write-Host "Function y RBAC: firma obligatoria, escritura, lectura idempotente y conflicto verificados. Evento sintético: $eventId"
} finally {
    $secret = $null; $body = $null; $conflict = $null
    $client.Dispose()
}
