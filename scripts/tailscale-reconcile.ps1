function Resolve-AndeslogTailscaleSettings {
    param(
        [string[]]$AwsState,
        [string[]]$AzureState,
        [hashtable]$AwsSettings,
        [hashtable]$AzureSettings,
        [string]$ActualFilesIp,
        [string]$AwsRouteCidr,
        [string]$AzureRuleCidr,
        [string]$AzureSshPublicKey
    )
    if ($AzureSshPublicKey -notmatch '^ssh-(ed25519|rsa) ') {
        throw 'No se pudo recuperar la clave SSH publica de la VM Azure; no se cambia su configuracion.'
    }
    $hasAwsRoute = $AwsState -contains 'aws_route.tailscale_files_test[0]'
    $hasAzureRule = $AzureState -contains 'azurerm_network_security_rule.files_from_tailscale_test[0]'
    if ($hasAwsRoute -or $hasAzureRule) {
        $parsed = $null
        if (-not [Net.IPAddress]::TryParse($ActualFilesIp, [ref]$parsed) -or
            $parsed.AddressFamily -ne [Net.Sockets.AddressFamily]::InterNetwork -or
            -not $ActualFilesIp.StartsWith('10.20.11.')) {
            throw 'No se pudo verificar la IP del endpoint Azure Files antes de recuperar la configuracion Tailscale.'
        }
        $expected = "$ActualFilesIp/32"
        if (($hasAwsRoute -and $AwsRouteCidr -cne $expected) -or
            ($hasAzureRule -and $AzureRuleCidr -cne $expected)) {
            throw 'La ruta o regla Tailscale no coincide con el endpoint actual; se detiene el despliegue.'
        }
        $AwsSettings['enable_tailscale_files_test'] = $true
        $AzureSettings['enable_tailscale_files_test'] = $true
        $AwsSettings['tailscale_files_private_ip'] = $ActualFilesIp
        $AzureSettings['tailscale_files_private_ip'] = $ActualFilesIp
    } else {
        # A failed run can have persisted intent before creating either rule.
        # Do not activate the path until registration and route approval pass.
        $AwsSettings['enable_tailscale_files_test'] = $false
        $AzureSettings['enable_tailscale_files_test'] = $false
        # A retained overlay can outlive all routers after Destroy. Approval of
        # an old fleet does not authorize routes through its replacement fleet.
        # Existing live HA is restored later from state by the HA reconciler.
        $AwsSettings['activate_tailscale_ha_routes'] = $false
        $AwsSettings['tailscale_ha_routers_verified'] = $false
        $hasExistingHa = ($AwsState -contains 'aws_instance.tailscale_router[1]') -or
            ($AzureState -contains 'azurerm_linux_virtual_machine.tailscale_router[1]') -or
            ($AzureState -contains 'azurerm_linux_virtual_machine.tailscale_router[2]') -or
            ($AwsState -contains 'aws_route_table.tailscale_ha["app-a"]') -or
            ($AwsState -contains 'aws_route_table.tailscale_ha["app-b"]')
        if (-not $hasExistingHa) {
            # Fresh bootstrap creates and authorizes the first path before the
            # HA stage. The caller's EnableTailscaleHa switch retains intent.
            $AwsSettings['enable_tailscale_ha'] = $false
            $AzureSettings['enable_tailscale_ha'] = $false
        }
        $AwsSettings['tailscale_files_private_ip'] = ''
        $AzureSettings['tailscale_files_private_ip'] = ''
    }
    $AwsSettings['enable_tailscale_router'] = $true
    $AzureSettings['enable_tailscale_router'] = $true
    $AzureSettings['tailscale_router_ssh_public_key'] = $AzureSshPublicKey
}

function Resolve-AndeslogTailscaleHaSettings {
    param([string[]]$AwsState, [string[]]$AzureState, [hashtable]$AwsSettings, [hashtable]$AzureSettings, $ExistingHa, [bool]$AllowStagedResume = $false)
    $hasAwsHa = $AwsState -contains 'aws_instance.tailscale_router[1]'
    $hasAzureHaB = $AzureState -contains 'azurerm_linux_virtual_machine.tailscale_router[1]'
    $hasAzureHaC = $AzureState -contains 'azurerm_linux_virtual_machine.tailscale_router[2]'
    $hasAzureHa = $hasAzureHaB -or $hasAzureHaC
    $hasHaRoutes = ($AwsState -contains 'aws_route_table.tailscale_ha["app-a"]') -or ($AwsState -contains 'aws_route_table.tailscale_ha["app-b"]')
    if (-not $hasAwsHa -and -not $hasAzureHa -and -not $hasHaRoutes) { return }
    if (-not $ExistingHa -or (-not $ExistingHa.enabled -and (-not $AllowStagedResume -or $hasHaRoutes))) { throw 'No se pudieron recuperar las preferencias HA desde el estado AWS.' }
    if ($hasHaRoutes -and (-not $ExistingHa.routes_active -or -not $hasAwsHa -or -not $hasAzureHaB -or -not $hasAzureHaC)) {
        throw 'Las rutas HA no coinciden con los routers y preferencias del estado.'
    }
    $AwsSettings['enable_tailscale_ha'] = $true
    $AzureSettings['enable_tailscale_ha'] = $true
    $AwsSettings['activate_tailscale_ha_routes'] = [bool]$ExistingHa.routes_active
    $AwsSettings['tailscale_ha_routers_verified'] = [bool]$ExistingHa.routes_active
    $AwsSettings['tailscale_ha_controller_enabled'] = [bool]$ExistingHa.controller_enabled
    $AwsSettings['tailscale_ha_lambda_role_arn'] = [string]$ExistingHa.role_arn
}

function Get-AndeslogStateCidr([string]$StateText, [string]$AttributeName) {
    if ($AttributeName -notin @('destination_cidr_block', 'destination_address_prefix')) { throw 'Atributo de ruta inesperado.' }
    $pattern = '(?m)^\s*' + [regex]::Escape($AttributeName) + '\s*=\s*"(?<cidr>[^"]+)"\s*$'
    $matchesFound = @([regex]::Matches($StateText, $pattern))
    if ($matchesFound.Count -ne 1) { throw "No se pudo verificar $AttributeName en el estado Terraform." }
    return $matchesFound[0].Groups['cidr'].Value
}

function Get-AndeslogVmStateAttribute([string]$StateText, [string]$AttributeName) {
    if ($AttributeName -notin @('name', 'resource_group_name')) { throw 'Atributo de VM inesperado.' }
    # Terraform state show indents top-level attributes by exactly four spaces;
    # nested disk/interface names must not be mistaken for the VM name.
    $pattern = '(?m)^ {4}' + [regex]::Escape($AttributeName) + '\s*=\s*"(?<value>[^"]+)"\s*$'
    $matchesFound = @([regex]::Matches($StateText, $pattern))
    if ($matchesFound.Count -ne 1) { throw "No se pudo verificar $AttributeName en el estado de la VM Azure." }
    return $matchesFound[0].Groups['value'].Value
}
