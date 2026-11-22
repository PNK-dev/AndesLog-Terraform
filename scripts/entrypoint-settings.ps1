function Resolve-AndeslogNotificationEmail {
    param([string]$ExplicitEmail, [string]$EnvironmentEmail, [string]$SettingsPath, [scriptblock]$Prompt)
    $email = $ExplicitEmail
    if (-not $email) { $email = $EnvironmentEmail }
    if (-not $email -and (Test-Path -LiteralPath $SettingsPath)) {
        try { $saved = Get-Content -LiteralPath $SettingsPath -Raw | ConvertFrom-Json }
        catch { throw 'No se pudo leer la configuracion local del correo; revisa el archivo de preferencias.' }
        if ($saved.PSObject.Properties.Name -contains 'notification_email') { $email = [string]$saved.notification_email }
    }
    if (-not $email) { $email = & $Prompt }
    $email = ([string]$email).Trim()
    try { $address = New-Object System.Net.Mail.MailAddress($email) } catch { throw 'Se necesita una direccion de correo valida para las alertas.' }
    if ($address.Address -cne $email -or $email.Length -gt 254) { throw 'Se necesita una direccion de correo valida para las alertas.' }
    return $email
}

function Save-AndeslogNotificationEmail([string]$SettingsPath, [string]$Email) {
    $directory = Split-Path -Parent $SettingsPath
    if (-not (Test-Path -LiteralPath $directory)) { New-Item -ItemType Directory -Path $directory -Force | Out-Null }
    $json = @{ notification_email = $Email } | ConvertTo-Json -Compress
    [IO.File]::WriteAllText($SettingsPath, $json, (New-Object System.Text.UTF8Encoding $false))
}

function Select-AndeslogAwsSession {
    if (-not (Get-Command aws -ErrorAction SilentlyContinue)) { throw 'Falta AWS CLI. Instalalo antes de continuar.' }
    # These entrypoints target the repository's lab in us-east-1. Set the CLI
    # region in the child process so named profiles do not need a separate
    # region setting and resource queries cannot silently use another region.
    $env:AWS_REGION = 'us-east-1'
    $env:AWS_DEFAULT_REGION = 'us-east-1'
    if ($env:AWS_PROFILE) { return }
    $expectedAccount = if ($env:ANDESLOG_AWS_ACCOUNT_ID) { $env:ANDESLOG_AWS_ACCOUNT_ID } else { '740512966122' }
    $previousPreference = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        $profiles = @('')
        $configuredProfiles = & aws configure list-profiles 2>$null
        if ($LASTEXITCODE -eq 0) { $profiles += @($configuredProfiles | Where-Object { $_ }) }
        foreach ($profile in ($profiles | Select-Object -Unique)) {
            $arguments = @('sts', 'get-caller-identity', '--query', 'Account', '--output', 'text', '--no-cli-pager')
            if ($profile) { $arguments += @('--profile', $profile) }
            $account = & aws @arguments 2>$null
            if ($LASTEXITCODE -eq 0 -and ($account | Out-String).Trim() -eq $expectedAccount) {
                if ($profile) { $env:AWS_PROFILE = $profile }
                return
            }
        }
    } finally { $ErrorActionPreference = $previousPreference }
}

function Get-AndeslogErpIngestFunctionName {
    param([string]$ResourceGroupName)
    if (-not (Get-Command az -ErrorAction SilentlyContinue)) { throw 'Falta Azure CLI.' }
    $raw = & az functionapp list -g $ResourceGroupName --query "[?tags.Purpose=='erp-event-ingest'].name" -o json
    if ($LASTEXITCODE -ne 0) { throw 'No se pudo consultar la Function de ingesta de Azure.' }
    try { $names = @($raw | Out-String | ConvertFrom-Json -ErrorAction Stop) }
    catch { throw 'No se pudo interpretar el inventario de Functions de Azure.' }
    if ($names.Count -gt 1) { throw 'Se encontraron varias Functions de ingesta; no se eligió ninguna.' }
    if ($names.Count -eq 0 -or -not $names[0]) { return '' }
    return [string]$names[0]
}
