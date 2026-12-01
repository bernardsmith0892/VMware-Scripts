<#
.SYNOPSIS
Safely run a script for multiple ESX hosts by sequentially placing them into and out of maintenance mode.

.PARAMETER VMHosts
ESX hosts to place into maintenance mode and run the commands on.

.PARAMETER ScriptBlock
A script to run on each ESX host while in maintenance mode. Uses $vmHost to reference the individual ESX host.

.PARAMETER EnterMaintenanceModeParameters
Additional `Set-VMHost` parameters to use when placing the ESX hosts into maintenance mode, such as VsanDataMigrationMode.

.PARAMETER ExitMaintenanceModeParameters
Additional `Set-VMHost` parameters to use when taking the ESX hosts out of maintenance mode.

.PARAMETER Reboot
Indicates that each ESX host must reboot after running the script.

.PARAMETER RebootReason
Reason provided for host reboots.

.PARAMETER StartupCheckInitialDelay
Specifies the initial delay in seconds before checking on an ESX host's status after rebooting. Defaults to 300 seconds.

.EXAMPLE
# Set the swap datastore for each ESX host
Connect-VIServer -Server vcenter.sddc.lab
$vmHosts = Get-VMHost
$swapDatastore = Get-Datastore -name "Swap-Datastore"
./Invoke-VMHostRollingMaintenanceScript.ps1 -VmHosts $vmHosts -EnterMaintenanceModeParameters @{VsanDataMigrationMode="EnsureAccessibility"} -ScriptBlock { Set-VMHost -VMHost $vmHost -VMSwapfileDatastore $swapDatastore } 

.EXAMPLE
# Enable SR-IOV on each ESX host and reboots
Connect-VIServer -Server vcenter.sddc.lab
Get-VMHost | ./Invoke-VMHostRollingMaintenanceScript.ps1 -Reboot -RebootReason "Enabling SR-IOV" -ScriptBlock { 
    $esxcli = Get-EsxCli -V2 -VMHost $vmHost
    $esxcli.system.module.parameters.set.Invoke(@{module="i40en"; parameterstring="max_vfs=4,4"})
}
#>

[CmdletBinding(SupportsShouldProcess, ConfirmImpact="High")]
param (
    [Parameter(ValueFromPipeline)]
    [VMware.VimAutomation.ViCore.Types.V1.Inventory.VMHost[]] $VMHosts,
    [Parameter(Mandatory)]
    [scriptblock] $ScriptBlock,
    [hashtable] $EnterMaintenanceModeParameters = @{},
    [hashtable] $ExitMaintenanceModeParameters = @{},
    [switch] $Reboot,
    [string] $RebootReason = "Rolling maintenance update",
    [int] $StartupCheckInitialDelay = 300
)

# Collect all VMHosts into a list to allow us to track total progress and estimate completion time
begin {
    $ErrorActionPreference = 'Stop'
    $allVmHosts = [System.Collections.Generic.List[VMware.VimAutomation.ViCore.Types.V1.Inventory.VMHost]]::new()
}
process {
    foreach ($vmHost in $VMHosts) {
        $allVmHosts.Add($vmHost)
    }
}

# Perform the rolling update on all collected ESX hosts and report the progress
end {
    $i = 1
    $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
    $estimatedSecondsRemaining = -1
    foreach ($vmHost in $allVmHosts) {
        $percentCompleted = 100 * ($i / $allVmHosts.Count)
        Write-Progress -Activity "Performing rolling maintenance on ESX hosts" -Status "$i of $($allVmHosts.Count)" -PercentComplete $percentCompleted -SecondsRemaining $estimatedSecondsRemaining

        # Put the host in maintenance mode
        Set-VMHost -State Maintenance -VMHost $vmHost @EnterMaintenanceModeParameters

        # Run the script block while the host is in maintenance mode. Uses $vmHost as the variable for the given ESX host within the script block.
        if ($PSCmdlet.ShouldProcess($vmHost.Name, "Invoke script block")) {
            & $ScriptBlock

            if ($Reboot) {
                # Restart the host
                Write-Verbose "Restarting $($vmHost.Name)..."
                Restart-VMHost -VMHost $vmHost -Reason $RebootReason -Confirm:$false

                # Wait for host to come back online
                Write-Verbose "Waiting for $($vmHost.Name) to come back online..."
                Start-Sleep -Seconds $StartupCheckInitialDelay 
                do {
                    Start-Sleep -Seconds 10
                    $vmHostStatus = Get-VMHost -Name $vmHost.Name
                } while ($vmHostStatus.ConnectionState -notlike "Maintenance")
            }
        }

        # Take the host out of maintenance mode
        Set-VMHost -State Connected -VMHost $vmHost @ExitMaintenanceModeParameters

        $estimatedSecondsPerHost = $stopwatch.Elapsed.TotalSeconds / $i
        $estimatedSecondsRemaining = ($allVmHosts.Count - $i) * $estimatedSecondsPerHost
        $i++
    }

    $stopwatch.Stop()
    Write-Progress -Activity "Performing rolling maintenance on ESX hosts" -Completed
}
