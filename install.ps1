<#
  Minecraft Devs - Game Panel Installer (Windows Server)

  Run in an elevated PowerShell:
    powershell -ExecutionPolicy Bypass -File .\install.ps1
    powershell -ExecutionPolicy Bypass -File .\install.ps1 -Select java,firewall,crafty -Java 17,21 -Yes

  Options (-Select): java, firewall, crafty, pufferpanel, amp, wsl
    java         Eclipse Temurin JDK (versions from -Java, default 17,21)
    firewall     Opens the ports for the selected panels + game ports
    crafty       Crafty Controller from source (Git + Python + service via scheduled task)
    pufferpanel  Opens the official download page (no stable direct link exists)
    amp          Opens the official AMP download page (needs a licence)
    wsl          WSL2 + Ubuntu 24.04 route for Pterodactyl/Pelican (NOT recommended for production)
  Pterodactyl, Pelican and Wings need Linux. On Windows they only run through WSL2.
#>
[CmdletBinding()]
param(
  [string[]]$Select = @(),
  [string[]]$Java = @('17','21'),
  [string]$GamePorts = '25565-25665',
  [switch]$Yes
)
$ErrorActionPreference = 'Stop'
$Brand = 'Minecraft Devs'
$Version = '1.0.0'
$CredFile = Join-Path $env:ProgramData 'mcdevs-panel-credentials.txt'

function Info($m) { Write-Host "[..] $m" -ForegroundColor Cyan }
function Ok($m)   { Write-Host "[ok] $m" -ForegroundColor Green }
function Warn($m) { Write-Host "[!!] $m" -ForegroundColor Yellow }
function Die($m)  { Write-Host "[xx] $m" -ForegroundColor Red; exit 1 }

if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
  Die 'Run this in an elevated (Administrator) PowerShell.'
}
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

Write-Host ''
Write-Host "  $Brand - Game Panel Installer (Windows) v$Version" -ForegroundColor Cyan
Write-Host ''

# ---------- menu ----------
$items = [ordered]@{
  java        = 'Java (Temurin JDK) - needed by Minecraft servers'
  firewall    = 'Windows Firewall rules for the panels + game ports'
  crafty      = 'Crafty Controller (native, from source)'
  pufferpanel = 'PufferPanel (opens official download page)'
  amp         = 'AMP by CubeCoders (opens official download page, paid licence)'
  wsl         = 'WSL2 + Ubuntu route for Pterodactyl/Pelican (fragile, testing only)'
}
if ($Select.Count -eq 0) {
  if ($Yes) { Die 'With -Yes you must pass -Select (e.g. -Select java,firewall,crafty).' }
  $keys = @($items.Keys); $i = 1
  Write-Host 'What do you want to install? (type numbers, e.g. 1 2 3)'
  foreach ($k in $keys) { Write-Host ("  {0}) {1}" -f $i, $items[$k]); $i++ }
  $ans = Read-Host 'Your choice [1 2 3]'
  if ([string]::IsNullOrWhiteSpace($ans)) { $ans = '1 2 3' }
  $Select = @()
  foreach ($n in ($ans -split '[ ,]+' | Where-Object { $_ })) {
    if ($n -notmatch '^[1-6]$') { Die "Invalid choice: $n" }
    $Select += $keys[[int]$n - 1]
  }
  if ($Select -contains 'java') {
    $j = Read-Host 'Java versions (8 17 21) [17 21]'
    if (-not [string]::IsNullOrWhiteSpace($j)) { $Java = $j -split '[ ,]+' | Where-Object { $_ } }
  }
}
foreach ($s in $Select) { if (-not $items.Contains($s)) { Die "Unknown option: $s" } }
foreach ($j in $Java) { if ($j -notin '8','17','21') { Die "Unsupported Java version: $j (use 8, 17, 21)" } }

function Download($url, $out) {
  Info "Downloading $url"
  Invoke-WebRequest -Uri $url -OutFile $out -UseBasicParsing
}
function Cred($line) { Add-Content -Path $CredFile -Value $line }
function Open-Fw($name, $ports) {
  foreach ($proto in 'TCP','UDP') {
    $rn = "$Brand - $name ($proto)"
    if (-not (Get-NetFirewallRule -DisplayName $rn -ErrorAction SilentlyContinue)) {
      New-NetFirewallRule -DisplayName $rn -Direction Inbound -Action Allow -Protocol $proto -LocalPort $ports | Out-Null
    }
  }
}

# ---------- Java ----------
function Install-Java {
  foreach ($v in $Java) {
    $msi = Join-Path $env:TEMP "temurin-$v.msi"
    Download "https://api.adoptium.net/v3/installer/latest/$v/ga/windows/x64/jdk/hotspot/normal/eclipse" $msi
    Info "Installing Temurin $v"
    $p = Start-Process msiexec.exe -ArgumentList "/i `"$msi`" ADDLOCAL=FeatureMain,FeatureEnvironment,FeatureJarFileRunWith,FeatureJavaHome /qn /norestart" -Wait -PassThru
    if ($p.ExitCode -notin 0,3010) { Die "Java $v installer failed (exit $($p.ExitCode))." }
    Remove-Item $msi -Force
  }
  Ok "Java installed: $($Java -join ', ') (open a new terminal to see it on PATH)"
}

# ---------- Crafty (from source) ----------
function Install-Crafty {
  $root = 'C:\crafty'
  $app = Join-Path $root 'crafty-4'
  $venv = Join-Path $root '.venv'
  New-Item -ItemType Directory -Force -Path $root | Out-Null

  if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
    $rel = Invoke-RestMethod 'https://api.github.com/repos/git-for-windows/git/releases/latest' -Headers @{ 'User-Agent' = 'mcdevs-installer' }
    $asset = $rel.assets | Where-Object { $_.name -match '^Git-.*-64-bit\.exe$' } | Select-Object -First 1
    if (-not $asset) { Die 'Could not find the Git for Windows installer. Install Git manually and re-run.' }
    $exe = Join-Path $env:TEMP $asset.name
    Download $asset.browser_download_url $exe
    Start-Process $exe -ArgumentList '/VERYSILENT /NORESTART' -Wait
  }
  $py = (Get-Command py -ErrorAction SilentlyContinue)
  if (-not $py -and -not (Get-Command python -ErrorAction SilentlyContinue)) {
    $exe = Join-Path $env:TEMP 'python-3.11.9-amd64.exe'
    Download 'https://www.python.org/ftp/python/3.11.9/python-3.11.9-amd64.exe' $exe
    Start-Process $exe -ArgumentList '/quiet InstallAllUsers=1 PrependPath=1 Include_test=0' -Wait
  }
  $env:Path = [Environment]::GetEnvironmentVariable('Path','Machine') + ';' + [Environment]::GetEnvironmentVariable('Path','User')

  if (-not (Test-Path (Join-Path $app '.git'))) { git clone --depth 1 https://gitlab.com/crafty-controller/crafty-4.git $app }
  if (Get-Command py -ErrorAction SilentlyContinue) { py -3 -m venv $venv } else { python -m venv $venv }
  & (Join-Path $venv 'Scripts\pip.exe') install --no-cache-dir -q -r (Join-Path $app 'requirements.txt')

  $taskName = 'Crafty Controller'
  $action = New-ScheduledTaskAction -Execute (Join-Path $venv 'Scripts\python.exe') -Argument 'main.py -d' -WorkingDirectory $app
  $trigger = New-ScheduledTaskTrigger -AtStartup
  $settings = New-ScheduledTaskSettingsSet -RestartCount 5 -RestartInterval (New-TimeSpan -Minutes 1) -ExecutionTimeLimit ([TimeSpan]::Zero) -StartWhenAvailable
  Unregister-ScheduledTask -TaskName $taskName -Confirm:$false -ErrorAction SilentlyContinue
  Register-ScheduledTask -TaskName $taskName -Action $action -Trigger $trigger -Settings $settings -User 'SYSTEM' -RunLevel Highest | Out-Null
  Start-ScheduledTask -TaskName $taskName

  $creds = Join-Path $app 'app\config\default-creds.txt'
  for ($t = 0; $t -lt 45 -and -not (Test-Path $creds); $t++) { Start-Sleep -Seconds 2 }
  Cred '== Crafty Controller =='
  Cred 'URL: https://localhost:8443 (self-signed certificate warning is normal)'
  Cred "First login: see $creds (change the password right away)"
  Ok 'Crafty Controller running on https://<server-ip>:8443'
}

# ---------- download pages (no stable direct links) ----------
function Open-Page($name, $url, $note) {
  Warn "$name has no stable direct download link, so I will not guess one."
  Write-Host "     $note"
  Write-Host "     $url"
  try { Start-Process $url } catch { }
}

# ---------- WSL2 route ----------
function Install-Wsl {
  Warn 'Pterodactyl/Pelican/Wings officially need Linux. WSL2 is fine for testing, not for production hosting.'
  $distro = 'Ubuntu-24.04'
  if (-not (Get-Command wsl.exe -ErrorAction SilentlyContinue)) { Die 'wsl.exe not found. This Windows version does not support WSL2.' }
  $have = (wsl.exe -l -q 2>$null) -replace "`0",'' | Where-Object { $_ -eq $distro }
  if (-not $have) {
    Info "Installing WSL2 + $distro (a reboot may be required)"
    wsl.exe --install -d $distro --no-launch
    if ($LASTEXITCODE -ne 0) { Warn 'WSL install returned an error. Reboot, then run this script again.' ; return }
    $init = Get-Command ubuntu2404.exe -ErrorAction SilentlyContinue
    if ($init) { & $init.Source install --root } else { Warn "Could not auto-initialise $distro. Reboot and start it once from the Start menu." ; return }
  }
  wsl.exe -d $distro -u root -- bash -c "printf '[boot]\nsystemd=true\n' > /etc/wsl.conf"
  wsl.exe --shutdown
  $linuxScript = Join-Path $PSScriptRoot 'install.sh'
  $wslPath = (wsl.exe -d $distro -u root -- wslpath -a ($linuxScript -replace '\\','/')) -replace "`0",''
  Ok "WSL2 ready. Now run the Linux installer inside it:"
  Write-Host "     wsl -d $distro -u root -- bash $wslPath"
  Write-Host '     (Panels reachable from the network need a port proxy or mirrored networking, see README.)'
}

# ---------- run ----------
New-Item -ItemType File -Force -Path $CredFile | Out-Null
Cred "# $Brand panel installer - $(Get-Date -Format s) - keep this file private"
icacls $CredFile /inheritance:r /grant:r 'Administrators:F' 'SYSTEM:F' | Out-Null

$fwPorts = @()
if ($Select -contains 'java')        { Install-Java }
if ($Select -contains 'crafty')      { Install-Crafty; $fwPorts += '8443' }
if ($Select -contains 'pufferpanel') { Open-Page 'PufferPanel' 'https://docs.pufferpanel.com/' 'Follow the Windows section of the docs, default web port is 8080, SFTP 5657.'; $fwPorts += '8080','5657' }
if ($Select -contains 'amp')         { Open-Page 'AMP' 'https://cubecoders.com/AMP' 'Download the Windows installer and enter your licence key. Default web port is 8080.'; $fwPorts += '8080' }
if ($Select -contains 'wsl')         { Install-Wsl }
if ($Select -contains 'firewall') {
  if ($fwPorts.Count) { Open-Fw 'Panels' ($fwPorts | Select-Object -Unique) }
  Open-Fw 'Game servers' @($GamePorts)
  Ok "Firewall rules added (panels: $($fwPorts -join ', '), game: $GamePorts)"
}

Write-Host ''
Write-Host "$Brand - done" -ForegroundColor Green
Write-Host "Logins: $CredFile (admins only, delete after saving them)"
