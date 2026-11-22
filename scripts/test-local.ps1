#requires -Version 5.1
<#
.SYNOPSIS
  Valida Terraform y ejecuta pruebas simuladas en una copia temporal aislada.
  No consulta ni modifica estados HCP o recursos de AWS/Azure.
#>
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$repo = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$tempRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\') + '\'
$work = Join-Path $tempRoot ('andeslog-local-tests-' + [guid]::NewGuid().ToString('N'))
$roots = @('environments\lab\aws', 'environments\lab\azure', 'environments\edge\azure', 'environments\recovery\aws-restore')
$savedEnv = @{}

function Copy-AndeslogTestTree([string]$source, [string]$destination) {
    New-Item -ItemType Directory -Path $destination -Force | Out-Null
    foreach ($item in Get-ChildItem -LiteralPath $source -Force) {
        if ($item.Name -in @('.terraform', '.git', '__pycache__', 'node_modules', '.lab-runtime')) { continue }
        if ($item.PSIsContainer) { Copy-AndeslogTestTree $item.FullName (Join-Path $destination $item.Name); continue }
        if ($item.Name -match '(^terraform\.tfvars|\.auto\.tfvars|\.tfstate|\.tfplan$|\.secret$|\.pem$|\.key$|^\.env)') { continue }
        Copy-Item -LiteralPath $item.FullName -Destination (Join-Path $destination $item.Name)
    }
}

function Assert-AndeslogMockTests([string]$root, [string]$relativeRoot) {
    foreach ($file in Get-ChildItem -LiteralPath (Join-Path $root 'tests') -Filter '*.tftest.hcl' -File) {
        $content = Get-Content -LiteralPath $file.FullName -Raw
        $runs = [regex]::Matches($content, '(?m)^\s*run\s+"').Count
        $plans = [regex]::Matches($content, '(?m)^\s*command\s*=\s*plan\s*$').Count
        if ($runs -eq 0 -or $runs -ne $plans -or $content -match '(?m)^\s*provider\s+"') { throw "La prueba $($file.Name) no usa exclusivamente planes con proveedores simulados." }
        if ($relativeRoot -like '*azure' -and $content -notmatch 'mock_provider\s+"azurerm"') { throw "Falta simular Azure en $($file.Name)." }
        if ($relativeRoot -like '*aws*' -and $content -notmatch 'mock_provider\s+"aws"') { throw "Falta simular AWS en $($file.Name)." }
        if ($relativeRoot -eq 'environments\lab\aws') {
            $bindings = [regex]::Matches($content, '(?m)^\s*providers\s*=\s*\{[^}]*aws\s*=\s*aws\.primary[^}]*aws\.dr\s*=\s*aws\.secondary').Count
            if ($bindings -ne $runs -or $content -notmatch 'mock_provider\s+"aws"\s*\{\s*alias\s*=\s*"primary"' -or $content -notmatch 'mock_provider\s+"aws"\s*\{\s*alias\s*=\s*"secondary"') {
                throw "Revisa el aislamiento de los proveedores AWS en $($file.Name)."
            }
        }
    }
}

function Invoke-AndeslogTerraform([string]$root, [string[]]$arguments) {
    $previous = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        & terraform "-chdir=$root" @arguments
        $code = $LASTEXITCODE
    } finally { $ErrorActionPreference = $previous }
    if ($code -ne 0) { throw "Terraform terminó con código $code en $root." }
}

try {
    if (-not (Get-Command terraform -ErrorAction SilentlyContinue)) { throw 'Instala Terraform 1.11 o posterior.' }
    New-Item -ItemType Directory -Path $work | Out-Null
    foreach ($directory in @('environments', 'modules', 'scripts')) { Copy-AndeslogTestTree (Join-Path $repo $directory) (Join-Path $work $directory) }

    # Remove credentials and remote backend configuration only inside the copy.
    foreach ($entry in Get-ChildItem Env:) {
        if ($entry.Name -match '^(TF_VAR_|TF_TOKEN_|AWS_|ARM_|AZURE_)' -or $entry.Name -in @('TF_CLOUD_ORGANIZATION', 'TF_CLI_CONFIG_FILE')) {
            $savedEnv[$entry.Name] = $entry.Value
            [Environment]::SetEnvironmentVariable($entry.Name, $null, 'Process')
        }
    }
    $env:AWS_EC2_METADATA_DISABLED = 'true'
    $env:AWS_SHARED_CREDENTIALS_FILE = Join-Path $work 'no-aws-credentials'
    $env:AWS_CONFIG_FILE = Join-Path $work 'no-aws-config'
    $env:AZURE_CONFIG_DIR = Join-Path $work 'no-azure-session'

    foreach ($relative in $roots) {
        $root = Join-Path $work $relative
        $versions = Join-Path $root 'versions.tf'
        $text = Get-Content -LiteralPath $versions -Raw
        $pattern = '(?ms)^\s*cloud\s*\{\s*workspaces\s*\{\s*name\s*=\s*"[^"]+"\s*\}\s*\}'
        if ([regex]::Matches($text, $pattern).Count -ne 1) { throw "No se pudo aislar el backend de $relative." }
        $text = [regex]::Replace($text, $pattern, '', 1)
        [IO.File]::WriteAllText($versions, $text, (New-Object Text.UTF8Encoding $false))
        Assert-AndeslogMockTests $root $relative
        Write-Host "[Local] Validando $relative"
        $providerDir = Join-Path (Join-Path $repo $relative) '.terraform\providers'
        $initArgs = @('init', '-backend=false', '-input=false', '-no-color')
        if (Test-Path -LiteralPath $providerDir) { $initArgs += "-plugin-dir=$providerDir" }
        Invoke-AndeslogTerraform $root $initArgs
        Invoke-AndeslogTerraform $root @('validate', '-no-color')
        Invoke-AndeslogTerraform $root @('test', '-no-color')
    }

    foreach ($test in @('test-rds-restore-guard.ps1', 'test-backup-rds.ps1', 'test-backup-rds-entrypoint.ps1', 'test-destroy-retains-data.ps1', 'test-recreate-retained-guard.ps1', 'test-dns-bootstrap.ps1', 'test-external-dns-entrypoint.ps1', 'test-dns-recreate.ps1', 'test-dns-destroy.ps1', 'test-one-command-entrypoints.ps1', 'test-tailscale-enroll.ps1', 'test-autoscaling.ps1')) {
        Write-Host "[Local] $test"
        & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $work "scripts\tests\$test")
        if ($LASTEXITCODE -ne 0) { throw "Falló la prueba local $test." }
    }
    Write-Host '[Local] Las pruebas terminaron. No se comprobó el funcionamiento real en la nube.'
} finally {
    foreach ($name in @('AWS_EC2_METADATA_DISABLED', 'AWS_SHARED_CREDENTIALS_FILE', 'AWS_CONFIG_FILE', 'AZURE_CONFIG_DIR')) { [Environment]::SetEnvironmentVariable($name, $null, 'Process') }
    foreach ($name in $savedEnv.Keys) { [Environment]::SetEnvironmentVariable($name, $savedEnv[$name], 'Process') }
    $resolved = [IO.Path]::GetFullPath($work)
    if ($resolved.StartsWith($tempRoot, [StringComparison]::OrdinalIgnoreCase) -and (Split-Path $resolved -Leaf) -like 'andeslog-local-tests-*' -and (Test-Path -LiteralPath $resolved)) {
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}
