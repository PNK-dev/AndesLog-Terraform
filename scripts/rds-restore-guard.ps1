function Resolve-AndeslogRdsRestoreSnapshot {
    param([string]$Requested, [string]$Saved, [string]$Existing, [bool]$DatabaseInState)

    foreach ($value in @($Requested, $Saved, $Existing)) {
        if ($value -and $value -cnotmatch '^(arn:aws:rds:[a-z0-9-]+:[0-9]{12}:snapshot:)?[A-Za-z][A-Za-z0-9-]{0,254}$') {
            throw 'Identificador de snapshot RDS inesperado; no se modifica la infraestructura.'
        }
    }
    if ($DatabaseInState) {
        # An empty output is also used for older state versions. Never guess
        # that changing a snapshot is harmless for an existing database.
        if (($Requested -and $Requested -cne $Existing) -or ($Saved -and $Saved -cne $Existing)) {
            throw 'No se puede cambiar el snapshot de una base existente mediante Deploy: Terraform podría reemplazarla. Usa el procedimiento de recuperación aislada.'
        }
        return $Existing
    }
    if ($Requested) { return $Requested }
    return $Saved
}

function Get-AndeslogRdsDestroySnapshotPolicy([string]$stateText) {
    # Destroy receives the last applied state, not newly edited tfvars.
    $skip = [regex]::Matches($stateText, '(?m)^\s*skip_final_snapshot\s*=\s*(true|false)\s*$')
    if ($skip.Count -ne 1) { throw 'No se pudo verificar la política de snapshot en el estado RDS.' }
    if ($skip[0].Groups[1].Value -ceq 'true') { return [pscustomobject]@{ skip = $true; id = '' } }
    $ids = [regex]::Matches($stateText, '(?m)^\s*final_snapshot_identifier\s*=\s*"([a-zA-Z][a-zA-Z0-9-]{0,62})"\s*$')
    if ($ids.Count -ne 1 -or $ids[0].Groups[1].Value -match '--' -or $ids[0].Groups[1].Value.EndsWith('-')) {
        throw 'No se pudo verificar el identificador del snapshot final en el estado RDS.'
    }
    return [pscustomobject]@{ skip = $false; id = $ids[0].Groups[1].Value }
}

function Assert-AndeslogPendingRdsSnapshot($Record, [string]$Account, [string]$Region, [string]$Database) {
    if (-not $Record -or $Record['account'] -cne $Account -or
        $Record['region'] -cne $Region -or $Record['db'] -cne $Database -or
        $Record['id'] -cnotmatch '^[A-Za-z][A-Za-z0-9-]{0,62}$' -or
        $Record['id'] -match '--' -or $Record['id'].EndsWith('-')) {
        throw 'El registro de snapshot pendiente no coincide con esta base, cuenta o region; revisalo antes de continuar.'
    }
}
