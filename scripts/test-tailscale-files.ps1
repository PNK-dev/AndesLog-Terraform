#requires -Version 5.1
<# Prueba TCP y negociacion SMB sin credenciales ni escrituras. #>
param(
    [string]$ExpectedAwsAccount = '740512966122',
    [string]$ExpectedAzureSubscription = 'fdd833d2-a0d8-4af0-a8d6-efa6d6ce5912'
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$azureRoot = Join-Path $root 'environments\lab\azure'
$awsRoot = Join-Path $root 'environments\lab\aws'
if (-not $env:TF_CLOUD_ORGANIZATION) { $env:TF_CLOUD_ORGANIZATION = 'AndesLog' }
$account = (& aws sts get-caller-identity --query Account --output text).Trim()
if ($LASTEXITCODE -ne 0 -or $account -cne $ExpectedAwsAccount) { throw 'Cuenta AWS inesperada.' }
$subscription = (& az account show --query id -o tsv).Trim()
if ($LASTEXITCODE -ne 0 -or $subscription -cne $ExpectedAzureSubscription) { throw 'Suscripcion Azure inesperada.' }
$filesIp = (& terraform "-chdir=$azureRoot" output -raw files_private_ip).Trim()
if ($LASTEXITCODE -ne 0 -or $filesIp -notmatch '^10\.20\.11\.(?:[0-9]{1,3})$') { throw 'IP del endpoint Files inesperada.' }
$asg = (& terraform "-chdir=$awsRoot" output -raw web_auto_scaling_group_name).Trim()
if ($LASTEXITCODE -ne 0 -or -not $asg) { throw 'No se obtuvo el nombre del ASG.' }
$raw = & aws ec2 describe-instances --region us-east-1 --filters "Name=tag:aws:autoscaling:groupName,Values=$asg" 'Name=instance-state-name,Values=running' --query 'Reservations[].Instances[].{id:InstanceId,ip:PrivateIpAddress}' --output json
if ($LASTEXITCODE -ne 0) { throw 'No se pudieron consultar las instancias del ERP.' }
$instances = ($raw | Out-String) | ConvertFrom-Json
$instances = @($instances)
$previousPreference = $ErrorActionPreference
try {
    $ErrorActionPreference = 'Continue'
    $haRaw = & terraform "-chdir=$awsRoot" output -json tailscale_ha_settings 2>$null
    $haCode = $LASTEXITCODE
} finally { $ErrorActionPreference = $previousPreference }
$haActive = $false
if ($haCode -eq 0) {
    $ha = ($haRaw | Out-String) | ConvertFrom-Json
    $haActive = $ha.routes_active -eq $true
}
$subnetPrefixes = if ($haActive) { @('10.10.11.', '10.10.12.') } else { @('10.10.11.') }
$selectedWeb = @()
foreach ($prefix in $subnetPrefixes) {
    $subnetInstances = @($instances | Where-Object { $_.ip -like "$prefix*" })
    if ($subnetInstances.Count -lt 1) { throw "La prueba requiere un nodo ERP activo en la subred $prefix*." }
    $selectedWeb += $subnetInstances[0]
}
$probe = @'
python3 - <<'PY'
import socket, struct
header = struct.pack('<4sHHIHHIIQIIQ16s', b'\xfeSMB', 64, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, bytes(16))
body = struct.pack('<HHHHI16sIHH', 36, 1, 1, 0, 0, bytes(16), 0, 0, 0) + struct.pack('<H', 0x0302)
payload = header + body
with socket.create_connection(('__FILES_IP__', 445), timeout=10) as sock:
    sock.sendall(struct.pack('>I', len(payload)) + payload)
    def read_exact(n):
        result = b''
        while len(result) < n:
            part = sock.recv(n-len(result))
            if not part:
                raise RuntimeError('respuesta SMB incompleta')
            result += part
        return result
    length = struct.unpack('>I', read_exact(4))[0]
    if length > 65536:
        raise RuntimeError('respuesta SMB demasiado grande')
    response = read_exact(length)
    if len(response) < 70 or response[:4] != b'\xfeSMB' or struct.unpack_from('<I', response, 8)[0] != 0:
        raise RuntimeError('negociacion SMB rechazada')
    print('SMB_NEGOTIATE_OK dialect=0x%04x' % struct.unpack_from('<H', response, 68)[0])
PY
'@
$probe = $probe.Replace('__FILES_IP__', $filesIp)
$payload = @{ commands = @($probe) } | ConvertTo-Json -Compress
$tempFile = [IO.Path]::GetTempFileName()
try {
    [IO.File]::WriteAllText($tempFile, $payload, (New-Object System.Text.UTF8Encoding $false))
    foreach ($web in $selectedWeb) {
        $online = $false
        for ($attempt = 0; $attempt -lt 36; $attempt++) {
            $ping = & aws ssm describe-instance-information --region us-east-1 --filters "Key=InstanceIds,Values=$($web.id)" --query 'InstanceInformationList[0].PingStatus' --output text
            if ($LASTEXITCODE -ne 0) { throw 'No se pudo consultar Systems Manager para el nodo ERP.' }
            if (($ping | Out-String).Trim() -eq 'Online') { $online = $true; break }
            if (($attempt % 6) -eq 0) { Write-Host "[Tailscale] Esperando al agente SSM del nodo $($web.id)..." }
            Start-Sleep -Seconds 5
        }
        if (-not $online) { throw "El nodo ERP $($web.id) no se registro en Systems Manager." }
        $commandId = (& aws ssm send-command --region us-east-1 --document-name AWS-RunShellScript --instance-ids $web.id --parameters "file://$tempFile" --query Command.CommandId --output text).Trim()
        if ($LASTEXITCODE -ne 0 -or $commandId -notmatch '^[0-9a-f-]{36}$') { throw 'No se pudo iniciar la prueba SSM.' }
        $success = $false
        for ($i = 0; $i -lt 20; $i++) {
            Start-Sleep -Seconds 2
            $rawResult = & aws ssm get-command-invocation --region us-east-1 --command-id $commandId --instance-id $web.id --output json
            if ($LASTEXITCODE -ne 0) { throw 'No se pudo consultar el resultado SSM.' }
            $result = $rawResult | ConvertFrom-Json
            if ($result.Status -eq 'Success' -and $result.StandardOutputContent -match 'SMB_NEGOTIATE_OK') {
                Write-Output "Conexion privada SMB comprobada desde $($web.id) hasta $filesIp`:445. $($result.StandardOutputContent.Trim())"
                $success = $true
                break
            }
            if ($result.Status -in @('Failed','Cancelled','TimedOut','Undeliverable','Terminated')) {
                throw "Fallo la prueba SSM para $($web.id): $($result.Status). $($result.StandardErrorContent) Revisa las rutas y la politica Tailscale TCP 445 hacia $filesIp."
            }
        }
        if (-not $success) { throw "La prueba SSM para $($web.id) no termino dentro del tiempo esperado." }
    }
} finally {
    Remove-Item -LiteralPath $tempFile -Force -ErrorAction SilentlyContinue
}
