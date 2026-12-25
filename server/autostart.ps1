# Starts the ink server hidden when you sign in to Windows, only for your account.
#   powershell -ExecutionPolicy Bypass -File server\autostart.ps1            create the task and start it
#   powershell -ExecutionPolicy Bypass -File server\autostart.ps1 -Restart   after a change of the server
#   powershell -ExecutionPolicy Bypass -File server\autostart.ps1 -Remove    delete the task
param([string]$Python, [switch]$Restart, [switch]$Remove)
$ErrorActionPreference = "Stop"
$name = "Ink server"
$server = Join-Path $PSScriptRoot "ink_server.py"

function Stop-InkServer {
    Stop-ScheduledTask -TaskName $name
    # The end of the task can leave its server running. A server that you started by hand has no --log.
    $all = Get-CimInstance Win32_Process
    $mine = $all | Where-Object { $_.Name -eq "python.exe" -and $_.CommandLine -like "*$server*--log*" }
    $claude = $all | Where-Object { $_.Name -eq "claude.exe" -and @($mine.ProcessId) -contains $_.ParentProcessId }
    @($mine) + @($claude) | Where-Object { $_ } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    Start-Sleep -Seconds 1
}

if ($Remove) {
    Stop-InkServer
    Unregister-ScheduledTask -TaskName $name -Confirm:$false
    "The task is deleted. Start the server by hand from now on."
    return
}
if (-not $Restart) {
    # The firewall rules are for python.exe, so pythonw.exe is not used. conhost hides the window.
    if (-not $Python) { $Python = (Get-Command python.exe).Source }
    $action = New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\conhost.exe" `
        -Argument "--headless `"$Python`" `"$server`" --log" -WorkingDirectory $PSScriptRoot
    $user = "$env:USERDOMAIN\$env:USERNAME"
    # At the sign-in, and again each 5 minutes in case the server stopped. If it runs, nothing occurs.
    $triggers = (New-ScheduledTaskTrigger -AtLogOn -User $user),
        (New-ScheduledTaskTrigger -Once -At (Get-Date).Date -RepetitionInterval (New-TimeSpan -Minutes 5))
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
        -MultipleInstances IgnoreNew -ExecutionTimeLimit ([TimeSpan]::Zero) -StartWhenAvailable
    $principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited
    Register-ScheduledTask -TaskName $name -Action $action -Trigger $triggers -Settings $settings -Principal $principal `
        -Description "Answers the pages of the iPad notebook." -Force | Out-Null
}
Stop-InkServer
Start-ScheduledTask -TaskName $name
Start-Sleep -Seconds 4
if ((Get-ScheduledTask -TaskName $name).State -eq "Running") { "The ink server runs in the background." }
else { "The task is ready, but the server did not start. If a server runs in a window, close it. The task starts within 5 minutes." }
