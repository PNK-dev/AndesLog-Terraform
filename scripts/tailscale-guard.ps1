function Assert-AndeslogTailscaleGuard {
    param(
        [string[]]$AwsState,
        [string[]]$AzureState,
        [hashtable]$AwsSettings,
        [hashtable]$AzureSettings,
        [bool]$ManagedVpnEnabled,
        [string]$ActualFilesIp,
        [bool]$AllowResume = $false
    )
    $hasAwsRouter = $AwsState -contains 'aws_instance.tailscale_router[0]'
    $hasAzureRouter = $AzureState -contains 'azurerm_linux_virtual_machine.tailscale_router[0]'
    if (-not $hasAwsRouter -and -not $hasAzureRouter) { return }
    if ((-not $AllowResume -and (-not $hasAwsRouter -or -not $hasAzureRouter)) -or
        $AwsSettings['enable_tailscale_router'] -ne $true -or $AzureSettings['enable_tailscale_router'] -ne $true) {
        throw 'Hay routers Tailscale en el estado, pero faltan sus preferencias locales o uno de los extremos. Se detiene Deploy para evitar cambios accidentales; consulta docs/TAILSCALE_PRUEBA.md.'
    }
    if ($ManagedVpnEnabled) {
        throw 'El enlace experimental Tailscale ya existe. Usa -SkipIntercloudVpn para evitar crear en paralelo la VPN administrada.'
    }
    $hasAwsHa = $AwsState -contains 'aws_instance.tailscale_router[1]'
    $hasAzureHa = ($AzureState -contains 'azurerm_linux_virtual_machine.tailscale_router[1]') -or ($AzureState -contains 'azurerm_linux_virtual_machine.tailscale_router[2]')
    if (($hasAwsHa -or $hasAzureHa) -and ($AwsSettings['enable_tailscale_ha'] -ne $true -or $AzureSettings['enable_tailscale_ha'] -ne $true)) {
        throw 'Existen routers HA en el estado, pero faltan sus preferencias: se detiene Deploy para evitar eliminarlos.'
    }
    $hasHaRoutes = ($AwsState -contains 'aws_route_table.tailscale_ha["app-a"]') -or ($AwsState -contains 'aws_route_table.tailscale_ha["app-b"]')
    if ($hasHaRoutes -and ($AwsSettings['activate_tailscale_ha_routes'] -ne $true -or $AwsSettings['tailscale_ha_routers_verified'] -ne $true)) {
        throw 'Las rutas HA ya existen, pero faltan sus preferencias locales: se detiene Deploy para protegerlas.'
    }
    $hasAwsFiles = $AwsState -contains 'aws_route.tailscale_files_test[0]'
    $hasAzureFiles = $AzureState -contains 'azurerm_network_security_rule.files_from_tailscale_test[0]'
    if ($hasAwsFiles -or $hasAzureFiles) {
        if ((-not $AllowResume -and (-not $hasAwsFiles -or -not $hasAzureFiles)) -or
            $AwsSettings['enable_tailscale_files_test'] -ne $true -or $AzureSettings['enable_tailscale_files_test'] -ne $true -or
            -not $ActualFilesIp -or $AwsSettings['tailscale_files_private_ip'] -cne $ActualFilesIp -or
            $AzureSettings['tailscale_files_private_ip'] -cne $ActualFilesIp) {
            throw 'La prueba SMB Tailscale tiene una configuracion incompleta o la IP del endpoint cambio. Deploy se detuvo para proteger las rutas existentes; consulta docs/TAILSCALE_PRUEBA.md.'
        }
    }
}
