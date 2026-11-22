#requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$source = Join-Path $PSScriptRoot '..\backup-rds.ps1'
$tokens = $null; $errors = $null
$ast = [Management.Automation.Language.Parser]::ParseFile($source, [ref]$tokens, [ref]$errors)
if ($errors.Count) { throw 'No se pudo analizar backup-rds.ps1.' }
foreach ($name in @('Get-CheckedSnapshot', 'New-CheckedSnapshot')) {
    $definition = @($ast.FindAll({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name }, $true))
    if ($definition.Count -ne 1) { throw "No se encontró $name." }
    Invoke-Expression $definition[0].Extent.Text
}
$script:commands = @()
$script:dbEncrypted = $true
$script:snapshotStatus = 'available'
$script:snapshotEncrypted = $true
$script:waitFails = $false
$script:createFails = $false
$script:testId = 'andeslog-lab-manual-20261113090000'
$script:testDb = 'andeslog-lab-postgres'
$script:testRegion = 'us-east-1'
$script:testAccount = '123456789012'
function Invoke-AwsSnapshotCommand([string[]]$Arguments) {
    $script:commands += "$($Arguments[0]) $($Arguments[1])"
    if ($Arguments[1] -eq 'describe-db-instances') { return (@{ id = $script:testDb; status = 'available'; engine = 'postgres'; encrypted = $script:dbEncrypted } | ConvertTo-Json -Compress) }
    if ($Arguments[1] -eq 'wait') { if ($script:waitFails) { throw 'wait failed' }; return '' }
    if ($Arguments[1] -eq 'create-db-snapshot' -and $script:createFails) { throw 'create failed' }
    if ($Arguments[1] -in @('create-db-snapshot', 'describe-db-snapshots')) {
        $arn = "arn:aws:rds:$($script:testRegion):$($script:testAccount):snapshot:$($script:testId)"
        return (@{ id = $script:testId; db = $script:testDb; arn = $arn; status = $script:snapshotStatus; encrypted = $script:snapshotEncrypted; type = 'manual' } | ConvertTo-Json -Compress)
    }
    throw 'Operación AWS simulada no esperada.'
}
$result = New-CheckedSnapshot $script:testId $script:testDb $script:testRegion $script:testAccount
if ($result.status -ne 'available' -or ($script:commands -join ',') -ne 'rds describe-db-instances,rds create-db-snapshot,rds wait,rds describe-db-snapshots') { throw 'No se verificó el snapshot completo.' }
$script:commands = @(); $script:dbEncrypted = $false; $blocked = $false
try { $null = New-CheckedSnapshot $script:testId $script:testDb $script:testRegion $script:testAccount } catch { $blocked = $true }
if (-not $blocked -or ($script:commands -contains 'rds create-db-snapshot')) { throw 'Una base sin cifrar debe rechazarse antes de crear el snapshot.' }
$script:dbEncrypted = $true; $script:createFails = $true; $script:commands = @(); $blocked = $false
try { $null = New-CheckedSnapshot $script:testId $script:testDb $script:testRegion $script:testAccount } catch { $blocked = $_.Exception.Message -match 'revisa en RDS' }
if (-not $blocked -or ($script:commands -contains 'rds wait')) { throw 'Un resultado de creación incierto debe indicar el snapshot y detenerse.' }
$script:createFails = $false
$script:dbEncrypted = $true; $script:waitFails = $true; $blocked = $false
try { $null = New-CheckedSnapshot $script:testId $script:testDb $script:testRegion $script:testAccount } catch { $blocked = $_.Exception.Message -match 'revisa su estado' }
if (-not $blocked) { throw 'Una espera fallida debe detenerse sin declarar éxito.' }
$script:waitFails = $false; $script:snapshotEncrypted = $false; $blocked = $false
try { $null = Get-CheckedSnapshot $script:testId $script:testDb $script:testRegion $script:testAccount } catch { $blocked = $true }
if (-not $blocked) { throw 'No debe aceptarse un snapshot no cifrado.' }
Write-Host 'OK: creación, origen cifrado, espera fallida y verificación del snapshot simulado.'
