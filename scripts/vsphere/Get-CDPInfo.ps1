<#
.SYNOPSIS
Lists physical NIC CDP information for ESX host uplinks.

.PARAMETER VMHosts
ESX hosts to view CDP information for.

.PARAMETER PhysicalNicNames
Names of physical uplink NICs to check.
#>
[CmdletBinding()]
param (
    [Parameter(ValueFromPipeline)]
    [VMware.VimAutomation.ViCore.Types.V1.Inventory.VMHost[]] $VMHosts,
    [string[]] $PhysicalNicNames
)

process {
    $networkViews = Get-View $VMHosts.ExtensionData.ConfigManager.NetworkSystem
    foreach ($view in $networkViews) {
        $cdpInfo = [PSCustomObject]@{
            Hostname = $view.DnsConfig.HostName
        }
        foreach ($vmnic in $PhysicalNicNames) {
            Add-Member -InputObject $cdpInfo -MemberType NoteProperty -Name "Connected Device - $vmnic" -Value $view.QueryNetworkHint($vmnic).ConnectedSwitchPort.DevId
            Add-Member -InputObject $cdpInfo -MemberType NoteProperty -Name "Connected Switchport - $vmnic" -Value $view.QueryNetworkHint($vmnic).ConnectedSwitchPort.PortId
        }

        $cdpInfo
    }
}