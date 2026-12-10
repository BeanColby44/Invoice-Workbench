#Requires -Version 5.1
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $ManagedDtsAssembly,
    [Parameter(Mandatory)] [string] $DotnetExecutable,
    [Parameter(Mandatory)] [string] $WorkbenchDll,
    [Parameter(Mandatory)] [string] $InvoiceCsv,
    [string] $OutputPath = (Join-Path $PSScriptRoot 'InvoiceIntake.dtsx')
)

$ErrorActionPreference = 'Stop'
function Resolve-File([string] $Path) {
    $file = Get-Item -LiteralPath $Path
    if ($file -isnot [System.IO.FileInfo]) { throw "Expected a file: $Path" }
    return $file.FullName
}

$dts = Resolve-File $ManagedDtsAssembly
$dotnet = Resolve-File $DotnetExecutable
$workbench = Resolve-File $WorkbenchDll
$csv = Resolve-File $InvoiceCsv
Add-Type -Path $dts

$package = New-Object Microsoft.SqlServer.Dts.Runtime.Package
$package.Name = 'InvoiceIntake'
$package.Description = 'Validate and match a scheduled invoice CSV against the workbench purchase-order register.'
$package.ProtectionLevel = [Microsoft.SqlServer.Dts.Runtime.DTSProtectionLevel]::DontSaveSensitive
$task = $package.Executables.Add('STOCK:ExecuteProcessTask')
$task.Name = 'Validate and import invoice batch'
$task.Properties['Executable'].SetValue($task, $dotnet)
$task.Properties['Arguments'].SetValue($task, ('"{0}" --import-csv "{1}"' -f $workbench, $csv))
$task.Properties['FailTaskIfReturnCodeIsNotSuccessValue'].SetValue($task, $true)
$task.Properties['SuccessValue'].SetValue($task, 0)
$application = New-Object Microsoft.SqlServer.Dts.Runtime.Application
$application.SaveToXml($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputPath), $package, $null)
