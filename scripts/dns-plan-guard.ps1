#requires -Version 5.1

function Assert-AndeslogDnsPlan($plan) {
    # This command synchronizes the primary target only. Recovery, deletion,
    # profile changes, and unfamiliar objects require a separately reviewed plan.
    $allowedCreates = @(
        'azurerm_resource_group.edge',
        'azurerm_traffic_manager_profile.erp',
        'azurerm_traffic_manager_external_endpoint.primary'
    )
    foreach ($item in @($plan.resource_changes)) {
        if (-not $item) { continue }
        $actions = @($item.change.actions)
        if ($actions.Count -eq 1 -and $actions[0] -eq 'no-op') { continue }
        if ($actions.Count -eq 1 -and $actions[0] -eq 'create' -and $item.address -cin $allowedCreates) { continue }
        if ($actions.Count -eq 1 -and $actions[0] -eq 'update' -and
            $item.address -ceq 'azurerm_traffic_manager_external_endpoint.primary') {
            $before = $item.change.before
            $after = $item.change.after
            $properties = @(@($before.PSObject.Properties.Name) + @($after.PSObject.Properties.Name) | Sort-Object -Unique | Where-Object { $_ -ne 'target' })
            foreach ($property in $properties) {
                $oldValue = $before.$property | ConvertTo-Json -Depth 30 -Compress
                $newValue = $after.$property | ConvertTo-Json -Depth 30 -Compress
                if ($oldValue -cne $newValue) { throw "El plan cambia $property del endpoint; requiere revisión manual." }
            }
            continue
        }
        throw "El plan DNS contiene un cambio no autorizado en $($item.address): $($actions -join ',')."
    }
}
