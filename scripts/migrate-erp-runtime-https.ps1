#requires -Version 5.1
param(
    [Parameter(Mandatory = $true)][string]$SecretArn,
    [Parameter(Mandatory = $true)][string]$LocalSecretFile
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'runtime-consistency-guard.ps1')

# This is a one-time transition of an existing HTTP lab. The running EC2s
# pick up the new version only after a controlled instance refresh.
$remoteJson = Get-AndeslogRuntimeSecretString $SecretArn
Assert-AndeslogRuntimeConsistency $LocalSecretFile $remoteJson 'development' 'alb'
$remote = $remoteJson | ConvertFrom-Json -ErrorAction Stop
if ($remote.PSObject.Properties['TRUST_CLOUDFRONT_PROTO'] -and $remote.TRUST_CLOUDFRONT_PROTO -eq 'true') {
    throw 'No se puede migrar automáticamente un ERP que confía en CloudFront.'
}
$remote.APP_ENV = 'production'
$remote | Add-Member -NotePropertyName TRUST_PROXY_PROTO -NotePropertyValue 'true' -Force
if ($remote.PSObject.Properties['TRUST_CLOUDFRONT_PROTO']) { $remote.PSObject.Properties.Remove('TRUST_CLOUDFRONT_PROTO') }
$updated = $remote | ConvertTo-Json -Compress -Depth 20

# The AWS CLI accepts a file to avoid putting secrets in process arguments.
# Protect an empty directory before writing the temporary JSON into it.
$dir = Join-Path ([IO.Path]::GetTempPath()) ('andeslog-https-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $dir -ErrorAction Stop | Out-Null
try {
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User
    $acl = New-Object Security.AccessControl.DirectorySecurity
    $acl.SetOwner($sid)
    $acl.SetAccessRuleProtection($true, $false)
    $inherit = [Security.AccessControl.InheritanceFlags]'ContainerInherit, ObjectInherit'
    $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule($sid, 'FullControl', $inherit, 'None', 'Allow')))
    Set-Acl -LiteralPath $dir -AclObject $acl
    $temp = Join-Path $dir 'runtime.json'
    [IO.File]::WriteAllText($temp, $updated, (New-Object Text.UTF8Encoding($false)))
    $region = ($SecretArn -split ':')[3]
    & aws secretsmanager put-secret-value --region $region --secret-id $SecretArn --secret-string "file://$temp" --output json --no-cli-pager | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'AWS no aceptó la versión segura del secreto ERP.' }

    $lines = @(Get-Content -LiteralPath $LocalSecretFile -Encoding UTF8 | Where-Object { $_ -notmatch '^(APP_ENV|TRUST_PROXY_PROTO|TRUST_CLOUDFRONT_PROTO)=' })
    $lines += @('APP_ENV=production', 'TRUST_PROXY_PROTO=true')
    Protect-AndeslogRuntimeSecret $LocalSecretFile
    [IO.File]::WriteAllText($LocalSecretFile, (($lines -join "`n") + "`n"), (New-Object Text.UTF8Encoding($false)))
    Assert-AndeslogRuntimeConsistency $LocalSecretFile $updated 'production' 'alb'
    Write-Host 'El secreto ERP quedó preparado para HTTPS; las instancias deben renovarse.'
} finally {
    $remoteJson = $null; $updated = $null; $remote = $null
    Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
}
