<#
.SYNOPSIS
Logs into a vSphere Supervisor and returns the token as an `ExecCredential` object to use with kubectl.

.DESCRIPTION
Logs into a vSphere Supervisor and returns the token as an `ExecCredential` object to use with kubectl.
Retrieves the username and password from 1Password and performs raw REST API calls to the supervisor's `/wcp/login` endpoint.
Saves the token to a local cache file and uses that saved token while it's still valid.

.INPUTS
Provide parameters as environment variables:

SupervisorServer - FQDN or IP address for the supervisor.
SupervisorUsernameReference - 1Password secret reference for the username.
SupervisorPasswordReference - 1Password secret reference for the password.
CacheLocation - File path for where to store the cached token.
[optional] GuestClusterName - Name of a VKS cluster if attempting to log into a VKS cluster instead of the supervisor.

.OUTPUTS
Returns an ExecCredential object for a vSphere Supervisor authentication token to standard output.

.EXAMPLE
# Example of a user definition in a kubeconfig file

- name: supervisor-admin-user-exec
  user:
    exec:
      apiVersion: client.authentication.k8s.io/v1beta1
      command: pwsh
      args:
      - -File
      - ~/scripts/Get-vSphereSupervisorExecCredential.ps1
      env:
      - name: SupervisorServer
        value: https://supervisor.vcf.lab
      - name: SupervisorUsernameReference
        value: op://VCF/supervisor-user/username
      - name: SupervisorPasswordReference
        value: op://VCF/supervisor-user/password
      - name: CacheLocation
        value: ~/.kube/cache/exec-token/supervisor-01
      interactiveMode: IfAvailable
      provideClusterInfo: false

.LINK
Kubernetes ExecCredential: https://kubernetes.io/docs/reference/access-authn-authz/authentication/#configuration
#>

# Check for a cached token
if (Test-Path -Path $Env:CacheLocation) {
    $cachedToken = Get-Content -Path $Env:CacheLocation
    $cachedTokenObject = $cachedToken | ConvertFrom-Json
    $expirationDate = Get-Date -Date $cachedTokenObject.status.expirationTimestamp

    # If the expiration date is not reached, return the cached token and exit
    if ($expirationDate -gt (Get-Date)) {
        Write-Output $cachedToken
        exit
    }
}

# Retrieve username and password from 1Password CLI
$ErrorActionPreference = 'Stop'
$SupervisorUsername = op read $Env:SupervisorUsernameReference
$SupervisorPassword = op read $Env:SupervisorPasswordReference | ConvertTo-SecureString -AsPlainText
$wcpCredential = New-Object System.Management.Automation.PSCredential($SupervisorUsername, $SupervisorPassword)

# Prepare payload if we're trying to log into a VKS cluster
if ($null -ne $Env:GuestClusterName) {
    $guestClusterInfo = @{ "guest_cluster_name" = $Env:GuestClusterName } | ConvertTo-Json
}

# Perform login request to vSphere Supervisor
$tokenRequest = Invoke-RestMethod -SkipCertificateCheck -Uri "$($Env:SupervisorServer)/wcp/login" -Authentication Basic -Credential $wcpCredential -Method POST -ContentType "application/json" -Body $guestClusterInfo

# Convert JWT payload to PowerShell object
$jwtPayload = $tokenRequest.session_id.Split(".")[1]
$paddedJwtPayload =  $jwtPayload.PadRight($jwtPayload.Length + (4 - $jwtPayload.Length % 4), '=')
$decodedJwtPayload = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($paddedJwtPayload))
$payload = $decodedJwtPayload | ConvertFrom-Json

# Convert expiration timestamp to RFC 3339 compliant date string
$expirationDate = [DateTimeOffset]::FromUnixTimeSeconds($payload.exp).ToString("yyyy-MM-ddTHH:mm:ssZ")

# Create ExecCredential output
$execCredential = @{ 
    apiVersion = "client.authentication.k8s.io/v1beta1";
    kind       = "ExecCredential";
    status     = @{
        expirationTimestamp = $expirationDate;
        token               = $tokenRequest.session_id;
    };
}

# Save ExecCredential to the cache
$execCredential | ConvertTo-Json -Depth 3 | New-Item -Path $Env:CacheLocation -ItemType "File" -Force | Out-Null

# Return ExecCredential to stdout
Write-Output ($execCredential | ConvertTo-Json -Depth 3)
