#Requires -Version 7.0
[CmdletBinding()]
param([string] $PlanOutput)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false

function Find-SqlTool([string] $Name) {
    $onPath = Get-Command "$Name.exe" -CommandType Application -ErrorAction SilentlyContinue |
        Select-Object -First 1
    if ($onPath) { return $onPath.Source }

    $installed = Get-ChildItem -Path @(
        "$env:ProgramFiles\Microsoft SQL Server\*\Tools\Binn\$Name.exe"
        "$env:ProgramFiles\Microsoft SQL Server\Client SDK\ODBC\*\Tools\Binn\$Name.exe"
    ) -File -ErrorAction SilentlyContinue | Sort-Object FullName -Descending | Select-Object -First 1
    if ($installed) { return $installed.FullName }

    throw "$Name.exe was not found. Install SQL Server Express LocalDB and the ODBC sqlcmd utility."
}

if (-not $IsWindows) { throw 'SQL Server Express LocalDB requires Windows.' }

$localDb = Find-SqlTool 'SqlLocalDB'
$sqlcmd = Find-SqlTool 'sqlcmd'
$instanceName = 'InvoiceVerification_' + [Guid]::NewGuid().ToString('N')
$server = "(localdb)\$instanceName"
$database = 'InvoiceWorkbenchVerification'
$connectionOptions = @('-S', $server, '-E', '-C', '-b', '-l', '30')

function Invoke-LocalSql([string] $DatabaseName, [string[]] $Options) {
    & $sqlcmd @connectionOptions -d $DatabaseName @Options
    if ($LASTEXITCODE -ne 0) { throw "sqlcmd failed for $DatabaseName with exit code $LASTEXITCODE." }
}

$seedInput = New-TemporaryFile
$instanceCreated = $false
$instanceStarted = $false
try {
    & $localDb create $instanceName
    if ($LASTEXITCODE -ne 0) { throw "Could not create LocalDB instance $instanceName." }
    $instanceCreated = $true

    & $localDb start $instanceName
    if ($LASTEXITCODE -ne 0) { throw "Could not start LocalDB instance $instanceName." }
    $instanceStarted = $true

    Invoke-LocalSql 'master' @('-Q', "CREATE DATABASE [$database];")
    Invoke-LocalSql $database @('-i', (Join-Path $PSScriptRoot '01-schema.sql'))
    Invoke-LocalSql $database @('-i', (Join-Path $PSScriptRoot '02-procedures.sql'))
    Invoke-LocalSql $database @('-i', (Join-Path $PSScriptRoot '06-intake.sql'))
    Invoke-LocalSql $database @('-i', (Join-Path $PSScriptRoot '07-reports.sql'))
    Invoke-LocalSql $database @('-i', (Join-Path $PSScriptRoot '10-orders.sql'))

    $seedPrefix = "EXEC sys.sp_set_session_context @key = N'InvoiceSeedRows', @value = 100000;`r`nGO`r`n"
    $seedScript = Get-Content -LiteralPath (Join-Path $PSScriptRoot '03-seed.sql') -Raw
    Set-Content -LiteralPath $seedInput.FullName -Value ($seedPrefix + $seedScript) -Encoding utf8
    Invoke-LocalSql $database @('-i', $seedInput.FullName)
    Invoke-LocalSql $database @('-i', (Join-Path $PSScriptRoot '04-verify.sql'))
    Invoke-LocalSql $database @('-i', (Join-Path $PSScriptRoot '08-verify-intake.sql'))
    Invoke-LocalSql $database @('-i', (Join-Path $PSScriptRoot '09-verify-reports.sql'))

    $planOptions = @('-i', (Join-Path $PSScriptRoot '05-compare-plans.sql'), '-y', '0', '-w', '65535')
    if ($PlanOutput) { $planOptions += @('-o', $PlanOutput) }
    Invoke-LocalSql $database $planOptions
    if ($PlanOutput) { Write-Host "Deep-page statistics and actual plans saved to $PlanOutput." }
}
finally {
    $cleanupFailed = $false
    if ($instanceStarted) {
        & $sqlcmd @connectionOptions -d master -Q "IF DB_ID(N'$database') IS NOT NULL DROP DATABASE [$database];"
        if ($LASTEXITCODE -ne 0) { $cleanupFailed = $true }
        & $localDb stop $instanceName
        if ($LASTEXITCODE -ne 0) { $cleanupFailed = $true }
    }
    if ($instanceCreated) {
        & $localDb delete $instanceName
        if ($LASTEXITCODE -ne 0) { $cleanupFailed = $true }
    }
    Remove-Item -LiteralPath $seedInput.FullName
    if ($cleanupFailed) { throw "LocalDB cleanup failed for $instanceName." }
}
