<#
  Minecraft Devs - Game Panel Installer (Windows Server)

  Run in an elevated PowerShell:
    powershell -ExecutionPolicy Bypass -File .\install.ps1
    powershell -ExecutionPolicy Bypass -File .\install.ps1 -Select java,firewall,crafty -Java 17,21 -Yes
    powershell -ExecutionPolicy Bypass -File .\install.ps1 -Uninstall script     (or: -Uninstall crafty)

  Asked when needed (or pass them):
    -Ip A               server IPv4 used in links (chosen from a list; -Yes = public IP)
    -CraftyPort P       Crafty web port (default 8443)
    -PufferPort P       PufferPanel web port to open (default 8080)
    -PufferSftpPort P   PufferPanel SFTP port to open (default 5657)
    -AmpPort P          AMP web port to open (default 8080)
  -Uninstall script   removes what this script itself added (firewall rules, saved logins). Panels stay.
  -Uninstall crafty   removes Crafty Controller (its folder is kept unless you type DELETE DATA)

  Crafty backup and update (PufferPanel and AMP are not covered, use their own backup tools):
    -Backup            back up Crafty's servers and settings now (7 kept)
    -ScheduleBackup    do that every night at 04:00
    -Update            back up, then update Crafty to the latest version

  Options (-Select): java, firewall, crafty, pufferpanel, amp, wsl
    java         Eclipse Temurin JDK (versions from -Java, default 21,25; Minecraft 26.x needs 25)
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
  [string[]]$Java = @('21','25'),
  [string]$GamePorts = '25565-25665',
  [string]$Ip = '',
  [string]$CraftyPort = '',
  [string]$PufferPort = '',
  [string]$PufferSftpPort = '',
  [string]$AmpPort = '',
  [ValidateSet('', 'crafty', 'script')][string]$Uninstall = '',
  [switch]$Backup,
  [switch]$ScheduleBackup,
  [switch]$Update,
  [switch]$Yes
)
$ErrorActionPreference = 'Stop'
$Brand = 'Minecraft Devs'
$Version = '1.0.0'
$CredFile = Join-Path $env:ProgramData 'mcdevs-panel-credentials.txt'
$CraftyRoot = 'C:\crafty'
$CraftyTask = 'Crafty Controller'
$BackupTask = "$Brand - Backup"
$DataDir = Join-Path $env:ProgramData 'mcdevs'
$BackupDir = Join-Path $DataDir 'backups'
# "powershell -File" passes 17,21 as one string, so split lists here
$Select = @($Select | ForEach-Object { $_ -split '[ ,]+' } | Where-Object { $_ })
$Java = @($Java | ForEach-Object { $_ -split '[ ,]+' } | Where-Object { $_ })
$GamePortsGiven = $PSBoundParameters.ContainsKey('GamePorts')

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
if ($Select.Count -eq 0 -and -not ($Uninstall -or $Backup -or $ScheduleBackup -or $Update)) {
  if ($Yes) { Die 'With -Yes you must pass -Select (e.g. -Select java,firewall,crafty).' }
  $keys = @($items.Keys); $i = 1
  Write-Host 'What do you want to install? (type numbers, e.g. 1 2 3)'
  foreach ($k in $keys) { Write-Host ("  {0}) {1}" -f $i, $items[$k]); $i++ }
  Write-Host '  7) Uninstall Crafty Controller'
  Write-Host '  8) Uninstall this script (panels stay)'
  Write-Host '  9) Back up Crafty now'
  Write-Host '  10) Back up Crafty every night'
  Write-Host '  11) Update Crafty'
  $ans = Read-Host 'Your choice [1 2 3]'
  if ([string]::IsNullOrWhiteSpace($ans)) { $ans = '1 2 3' }
  $Select = @()
  foreach ($n in ($ans -split '[ ,]+' | Where-Object { $_ })) {
    if ($n -eq '7') { $Uninstall = 'crafty'; continue }
    if ($n -eq '8') { $Uninstall = 'script'; continue }
    if ($n -eq '9') { $Backup = $true; continue }
    if ($n -eq '10') { $ScheduleBackup = $true; continue }
    if ($n -eq '11') { $Update = $true; continue }
    if ($n -notmatch '^[1-6]$') { Die "Invalid choice: $n" }
    $Select += $keys[[int]$n - 1]
  }
  if ($Select -contains 'java') {
    $j = Read-Host 'Java versions (8 17 21 25) [21 25]'
    if (-not [string]::IsNullOrWhiteSpace($j)) { $Java = $j -split '[ ,]+' | Where-Object { $_ } }
  }
}
foreach ($s in $Select) { if (-not $items.Contains($s)) { Die "Unknown option: $s" } }
foreach ($j in $Java) { if ($j -notin '8','17','21','25') { Die "Unsupported Java version: $j (use 8, 17, 21, 25)" } }

function Download($url, $out) {
  Info "Downloading $url"
  Invoke-WebRequest -Uri $url -OutFile $out -UseBasicParsing
}
function Cred($line) { Add-Content -Path $CredFile -Value $line }
function Open-Fw($name, $ports, [bool]$Update = $true) {
  foreach ($proto in 'TCP','UDP') {
    $rn = "$Brand - $name ($proto)"
    if (-not (Get-NetFirewallRule -DisplayName $rn -ErrorAction SilentlyContinue)) {
      New-NetFirewallRule -DisplayName $rn -Direction Inbound -Action Allow -Protocol $proto -LocalPort $ports | Out-Null
    } elseif ($Update) {
      Set-NetFirewallRule -DisplayName $rn -LocalPort $ports
    }
  }
}
function Get-FwPorts($name) { # ports of an existing rule of ours, empty if there is none
  $r = Get-NetFirewallRule -DisplayName "$Brand - $name (TCP)" -ErrorAction SilentlyContinue
  if ($r) { @(($r | Get-NetFirewallPortFilter).LocalPort) } else { @() }
}

# ---------- server IP ----------
function Get-ServerIps { # public IP first; loopback and virtual WSL/Docker adapters are left out
  $public = ''
  try { $public = ([string](Invoke-RestMethod 'https://api.ipify.org' -TimeoutSec 8)).Trim() } catch { }
  if ($public -notmatch '^\d+(\.\d+){3}$') { $public = '' }
  $nics = @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
    Where-Object { $_.IPAddress -notmatch '^(127\.|169\.254\.)' -and $_.InterfaceAlias -notmatch 'Loopback|WSL|Docker|Default Switch' })
  $list = @()
  if ($public -and ($nics.IPAddress -notcontains $public)) { $list += [pscustomobject]@{ Ip = $public; Label = 'public IP (NAT/floating, not on a network card)' } }
  foreach ($n in ($nics | Sort-Object { $_.IPAddress -ne $public })) {
    $kind = 'public'
    if ($n.IPAddress -match '^(10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.|100\.(6[4-9]|[7-9]\d|1[01]\d|12[0-7])\.)') { $kind = 'private' }
    $list += [pscustomobject]@{ Ip = $n.IPAddress; Label = "$kind IP on $($n.InterfaceAlias)" }
  }
  return $list
}
function Select-ServerIp {
  if ($Ip) {
    if ($Ip -notmatch '^\d+(\.\d+){3}$') { Die '-Ip must be an IPv4 address.' }
    return $Ip
  }
  $list = @(Get-ServerIps)
  if (-not $list.Count) { Warn 'No IP address found, using localhost.'; return 'localhost' }
  if ($Yes) { return $list[0].Ip }
  Write-Host 'Which IP address should the panels use?'
  for ($i = 0; $i -lt $list.Count; $i++) { Write-Host ("  {0}) {1,-15}  {2}" -f ($i + 1), $list[$i].Ip, $list[$i].Label) }
  $n = Read-Host 'Your choice [1]'
  if ([string]::IsNullOrWhiteSpace($n)) { $n = '1' }
  if ($n -notmatch '^[1-9]\d{0,2}$' -or [int]$n -gt $list.Count) { Die "Invalid choice: $n" }
  return $list[[int]$n - 1].Ip
}

# ---------- ports ----------
$Claimed = @{}
function Get-PortProblem([string]$port, [string]$current) { # empty = the port can be used
  if ($port -notmatch '^[1-9]\d{0,4}$' -or [int]$port -gt 65535) { return 'not a port number (1-65535)' }
  if ($port -eq '3389') { return 'used by Remote Desktop' }
  if ($Claimed.ContainsKey($port)) { return 'already chosen for another service' }
  # $current = the port this panel already has, so it may be busy with the panel itself
  if ($port -ne $current -and (Get-NetTCPConnection -State Listen -LocalPort ([int]$port) -ErrorAction SilentlyContinue)) { return 'already in use on this server' }
  return ''
}
function Resolve-Port([string]$label, [string]$given, [string]$default, [string]$current, [string]$flag) {
  $value = $given
  while ($true) {
    if (-not $value) {
      if (-not $Yes) { $value = Read-Host "Port for $label [$default]" }
      if (-not $value) { $value = $default }
    }
    $why = Get-PortProblem $value $current
    if (-not $why) { break }
    if ($given -or $Yes) { Die "Port $value for ${label}: $why. Pass $flag with another port." }
    Warn "Port ${value}: $why. Pick another one."
    $value = ''
  }
  $Claimed[$value] = $label
  return $value
}

# ---------- Crafty helpers ----------
function Test-Crafty { (Test-Path (Join-Path $CraftyRoot 'crafty-4')) -or [bool](Get-ScheduledTask -TaskName $CraftyTask -ErrorAction SilentlyContinue) }
function Get-CraftyConfig { Join-Path $CraftyRoot 'crafty-4\app\config\config.json' }
function Get-CraftyPort { # port in Crafty's config, empty if there is no config yet
  $f = Get-CraftyConfig
  if ((Test-Path $f) -and ([IO.File]::ReadAllText($f) -match '"https_port"\s*:\s*(\d+)')) { return $Matches[1] }
  return ''
}
function Stop-Crafty { # stops the task, Crafty itself and the game servers it started
  # list the processes first: once Crafty is gone its game servers cannot be traced to it
  $all = @(Get-CimInstance Win32_Process)
  $ids = @($all | Where-Object { $_.ProcessId -ne $PID -and $_.Name -match '^(python|pythonw|py|java|javaw)\.exe$' -and "$($_.ExecutablePath) $($_.CommandLine)" -like "*$CraftyRoot\*" } | ForEach-Object { $_.ProcessId })
  for ($i = 0; $i -lt $ids.Count; $i++) {   # add child processes (the list grows while we walk it)
    $ids += @($all | Where-Object { $_.ParentProcessId -eq $ids[$i] -and $ids -notcontains $_.ProcessId } | ForEach-Object { $_.ProcessId })
  }
  Stop-ScheduledTask -TaskName $CraftyTask -ErrorAction SilentlyContinue
  if (-not $ids.Count) { return }
  foreach ($id in $ids) { Stop-Process -Id $id -Force -ErrorAction SilentlyContinue }
  Wait-Process -Id $ids -Timeout 15 -ErrorAction SilentlyContinue
  $left = @(Get-Process -Id $ids -ErrorAction SilentlyContinue)
  if ($left.Count) { Die "Could not stop these processes: $(($left | ForEach-Object { $_.Id }) -join ', '). Stop them, then run this again." }
}
function Set-CraftyPort([string]$port) { # Crafty writes config.json on its first start
  $f = Get-CraftyConfig
  for ($t = 0; $t -lt 45 -and -not (Get-CraftyPort); $t++) { Start-Sleep -Seconds 2 }
  $old = Get-CraftyPort
  if (-not $old) { Warn "Could not set Crafty's port: change https_port in $f, then restart the '$CraftyTask' task."; return }
  if ($old -eq $port) { return }
  # restart only after Crafty finished starting (database and first login come before the web server)
  for ($t = 0; $t -lt 90 -and -not (Get-NetTCPConnection -State Listen -LocalPort ([int]$old) -ErrorAction SilentlyContinue); $t++) { Start-Sleep -Seconds 2 }
  if (-not (Get-NetTCPConnection -State Listen -LocalPort ([int]$old) -ErrorAction SilentlyContinue)) { Warn "Crafty did not start, so its port was not changed. Change https_port in $f, then restart the '$CraftyTask' task."; return }
  Stop-Crafty
  $text = [IO.File]::ReadAllText($f) -replace '("https_port"\s*:\s*)\d+', "`${1}$port"
  $text = $text -replace "(`"base_url`"\s*:\s*`"[^`"]*:)$old`"", "`${1}$port`""   # used by passkeys
  [IO.File]::WriteAllText($f, $text, (New-Object Text.UTF8Encoding($false)))   # no BOM: Crafty cannot read one
  Start-ScheduledTask -TaskName $CraftyTask
}

# ---------- backup / update ----------
function Test-OthersWrite($dir) { # can anyone besides admins, SYSTEM or TrustedInstaller change this folder?
  $trusted = 'S-1-5-32-544','S-1-5-18','S-1-3-0','S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464'
  $write = 0x500D0156   # write, append, delete, change permissions or owner, generic write/all
  $rules = (Get-Acl -LiteralPath $dir).GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier])
  [bool]($rules | Where-Object { $_.AccessControlType -eq 'Allow' -and $_.IdentityReference.Value -notin $trusted -and ([int]$_.FileSystemRights -band $write) })
}
function Protect-Dir($dir) { # only admins and SYSTEM: SYSTEM tasks run code from these folders
  $acl = New-Object Security.AccessControl.DirectorySecurity
  $acl.SetSecurityDescriptorSddlForm('O:BAG:BAD:PAI(A;OICI;FA;;;BA)(A;OICI;FA;;;SY)')
  if (-not (Test-Path -LiteralPath $dir)) { [IO.Directory]::CreateDirectory($dir, $acl) | Out-Null } # protected from the first moment
  # checked even right after creating: CreateDirectory silently accepts a folder someone else made first
  # locking a folder afterwards does not undo what somebody already put in it, so refuse it instead
  if ((Get-Item -LiteralPath $dir -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { Die "$dir is a link, refusing to use it." }
  $owner = (Get-Acl -LiteralPath $dir).GetOwner([Security.Principal.SecurityIdentifier]).Value
  if ($owner -notin 'S-1-5-32-544','S-1-5-18' -or (Test-OthersWrite $dir)) {
    Die "$dir can be changed by normal users, so its contents cannot be trusted. Copy your worlds out, run -Uninstall crafty (or remove the folder), then install again."
  }
}
function Backup-Crafty {
  $app = Join-Path $CraftyRoot 'crafty-4'
  if (-not (Test-Path (Join-Path $app 'servers'))) { Die 'Nothing to back up: Crafty Controller has no servers folder here.' }
  $tar = Join-Path $env:SystemRoot 'System32\tar.exe'   # not the GNU tar Git may put on PATH: it cannot read C:\ paths
  if (-not (Test-Path $tar)) { Die 'tar.exe is missing (it ships with Windows Server 2019 and newer).' }
  Protect-Dir $DataDir
  New-Item -ItemType Directory -Force -Path $BackupDir | Out-Null
  $need = (Get-ChildItem (Join-Path $app 'servers') -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
  $free = (Get-PSDrive -Name $BackupDir.Substring(0,1)).Free
  if ($free -lt ($need / 2 + 100MB)) { Die 'Not enough free disk space for a backup.' }
  $out = Join-Path $BackupDir "crafty-$(Get-Date -Format yyyyMMdd-HHmmss).tar.gz"
  # copied while running: stopping Crafty would kill the game servers. For a guaranteed clean copy stop them in the panel first.
  Info 'Backing up Crafty servers and settings'
  & $tar -czf $out --exclude=session.lock -C $app servers app/config
  $code = $LASTEXITCODE
  & $tar -tzf $out | Out-Null
  if ($LASTEXITCODE -ne 0) { Remove-Item -LiteralPath $out -Force -ErrorAction SilentlyContinue; Die 'Backup failed.' }
  if ($code -ne 0) { Warn 'Some files were locked or changed while copying. Stop the game servers and run -Backup again for a clean copy.' }
  Get-ChildItem $BackupDir -Filter 'crafty-*.tar.gz' | Sort-Object Name -Descending | Select-Object -Skip 7 | Remove-Item -Force
  Ok "Backup: $out"
  Write-Host "     Restore: stop Crafty, then  tar -xzf `"$out`" -C `"$app`""
}
function Register-Backup {
  if (-not (Test-Crafty)) { Die 'Crafty Controller is not installed here.' }
  if (-not $PSCommandPath) { Die 'Run install.ps1 from a file to schedule backups.' }
  Protect-Dir $DataDir
  $copy = Join-Path $DataDir 'install.ps1'
  if ($PSCommandPath -ne $copy) { # delete first so the new file gets the folder's permissions
    if (Test-Path -LiteralPath $copy) { Remove-Item -LiteralPath $copy -Force }
    Copy-Item -LiteralPath $PSCommandPath -Destination $copy
  }
  $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -ExecutionPolicy Bypass -File `"$copy`" -Backup -Yes"
  $settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -ExecutionTimeLimit (New-TimeSpan -Hours 6)
  Register-ScheduledTask -TaskName $BackupTask -Action $action -Trigger (New-ScheduledTaskTrigger -Daily -At '04:00') -Settings $settings -User 'SYSTEM' -RunLevel Highest -Force | Out-Null
  Ok "Nightly backup at 04:00 -> $BackupDir"
}
function Update-Crafty {
  $app = Join-Path $CraftyRoot 'crafty-4'
  if (-not (Test-Path (Join-Path $app '.git'))) { Die 'Crafty Controller was not installed from source by this script.' }
  if (-not (Get-Command git -ErrorAction SilentlyContinue)) { Die 'git not found.' }
  $games = @(Get-CimInstance Win32_Process | Where-Object { $_.Name -match '^javaw?\.exe$' -and "$($_.ExecutablePath) $($_.CommandLine)" -like "*$CraftyRoot\*" })
  if ($games.Count) { Die 'Game servers are running. Stop them in the Crafty panel, then run -Update again.' }
  Protect-Dir $CraftyRoot
  Backup-Crafty
  Stop-Crafty
  try {
    git -c core.hooksPath=NUL -C $app pull --ff-only
    if ($LASTEXITCODE -ne 0) { Die 'git pull failed, Crafty was not changed.' }
    & (Join-Path $CraftyRoot '.venv\Scripts\pip.exe') install --no-cache-dir -q -r (Join-Path $app 'requirements.txt')
    if ($LASTEXITCODE -ne 0) { Die 'pip failed. The backup made just now is in the backups folder.' }
    Ok 'Crafty updated.'
  } finally { Start-ScheduledTask -TaskName $CraftyTask }
}

# ---------- uninstall ----------
function Uninstall-Crafty {
  if (-not (Test-Crafty)) { Die 'Crafty Controller is not installed here.' }
  Warn 'This removes Crafty Controller. Its game servers will be stopped: stop them in the web panel first.'
  if ((Read-Host 'Type crafty to confirm') -cne 'crafty') { Die 'Cancelled (nothing was removed).' }
  $purge = (Read-Host "To also DELETE $CraftyRoot (servers, worlds, backups) type DELETE DATA, otherwise press Enter") -ceq 'DELETE DATA'
  Stop-Crafty
  Unregister-ScheduledTask -TaskName $CraftyTask -Confirm:$false -ErrorAction SilentlyContinue
  Unregister-ScheduledTask -TaskName $BackupTask -Confirm:$false -ErrorAction SilentlyContinue
  foreach ($proto in 'TCP','UDP') { Remove-NetFirewallRule -DisplayName "$Brand - crafty ($proto)" -ErrorAction SilentlyContinue }
  if (Get-FwPorts 'Panels') { Warn "The older shared rule '$Brand - Panels' is still there; remove it in Windows Firewall if nothing else needs it." }
  if (Test-Path $CraftyRoot) {
    if ($purge) { Remove-Item -LiteralPath $CraftyRoot -Recurse -Force; Ok 'Crafty and its data deleted.' }
    else {
      $kept = "$CraftyRoot.removed-$(Get-Date -Format yyyyMMdd-HHmmss)"
      Move-Item -LiteralPath $CraftyRoot -Destination $kept
      Ok "Crafty removed. Its folder was kept at $kept"
    }
  } else { Ok 'Crafty removed.' }
  Write-Host 'Java, Git and Python were left installed.'
}
function Uninstall-Script {
  Warn 'This removes what the installer itself added. Installed panels, Java, Git, Python and WSL stay.'
  if ((Read-Host 'Type uninstall to confirm') -cne 'uninstall') { Die 'Cancelled (nothing was removed).' }
  if (Test-Crafty) { Warn 'Crafty is still installed. Without its firewall rule players and admins may lose access.' }
  if ((Read-Host "Remove the '$Brand' firewall rules? (y/n) [n]") -match '^[Yy]') {
    Get-NetFirewallRule -DisplayName "$Brand - *" -ErrorAction SilentlyContinue | Remove-NetFirewallRule
    Ok 'Firewall rules removed.'
  }
  if (Test-Path $CredFile) {
    if ((Read-Host "To also DELETE the saved logins ($CredFile) type DELETE DATA, otherwise press Enter") -ceq 'DELETE DATA') {
      Remove-Item -LiteralPath $CredFile -Force; Ok 'Saved logins deleted.'
    } else { Write-Host "Kept: $CredFile" }
  }
  Unregister-ScheduledTask -TaskName $BackupTask -Confirm:$false -ErrorAction SilentlyContinue
  Remove-Item -LiteralPath (Join-Path $DataDir 'install.ps1') -Force -ErrorAction SilentlyContinue
  if (Test-Path $BackupDir) { Write-Host "Kept: $BackupDir" }
  Ok 'Done. The nightly backup job is removed; you can delete install.ps1 yourself.'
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
  $root = $CraftyRoot
  $app = Join-Path $root 'crafty-4'
  $venv = Join-Path $root '.venv'
  Protect-Dir $root   # Crafty runs as SYSTEM: normal users must not be able to change its files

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

  $taskName = $CraftyTask
  $action = New-ScheduledTaskAction -Execute (Join-Path $venv 'Scripts\python.exe') -Argument 'main.py -d' -WorkingDirectory $app
  $trigger = New-ScheduledTaskTrigger -AtStartup
  $settings = New-ScheduledTaskSettingsSet -RestartCount 5 -RestartInterval (New-TimeSpan -Minutes 1) -ExecutionTimeLimit ([TimeSpan]::Zero) -StartWhenAvailable
  Unregister-ScheduledTask -TaskName $taskName -Confirm:$false -ErrorAction SilentlyContinue
  Register-ScheduledTask -TaskName $taskName -Action $action -Trigger $trigger -Settings $settings -User 'SYSTEM' -RunLevel Highest | Out-Null
  Start-ScheduledTask -TaskName $taskName
  Set-CraftyPort $CraftyPort

  $creds = Join-Path $app 'app\config\default-creds.txt'
  for ($t = 0; $t -lt 45 -and -not (Test-Path $creds); $t++) { Start-Sleep -Seconds 2 }
  Cred '== Crafty Controller =='
  Cred "URL: https://${ServerIp}:$CraftyPort (self-signed certificate warning is normal)"
  Cred "First login: see $creds (change the password right away)"
  for ($t = 0; $t -lt 30 -and -not (Get-NetTCPConnection -State Listen -LocalPort ([int]$CraftyPort) -ErrorAction SilentlyContinue); $t++) { Start-Sleep -Seconds 2 }
  if (Get-NetTCPConnection -State Listen -LocalPort ([int]$CraftyPort) -ErrorAction SilentlyContinue) { Ok "Crafty Controller running on https://${ServerIp}:$CraftyPort" }
  else { Warn "Crafty is not listening on port $CraftyPort yet. Check $app\logs, or the '$CraftyTask' scheduled task." }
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
if ($Uninstall -and $Select.Count) { Die 'Uninstall and install cannot be combined.' }
if ($Uninstall -eq 'crafty') { Uninstall-Crafty }
if ($Uninstall -eq 'script') { Uninstall-Script }
if ($Uninstall) { exit 0 }
if ($Update) { Update-Crafty }
elseif ($Backup) { Backup-Crafty }
if ($ScheduleBackup) { Register-Backup }
if (($Backup -or $ScheduleBackup -or $Update) -and -not $Select.Count) { exit 0 }

# questions first, so nothing is installed when an answer is wrong
$ServerIp = ''
if (@($Select | Where-Object { $_ -in 'crafty','pufferpanel','amp' }).Count) { $ServerIp = Select-ServerIp }
if ($Select -contains 'crafty') {
  $cur = Get-CraftyPort
  $def = '8443'; if ($cur) { $def = $cur }
  $CraftyPort = Resolve-Port 'Crafty (web)' $CraftyPort $def $cur '-CraftyPort'
  if ($cur -and $cur -ne $CraftyPort -and -not $Yes) { $null = Read-Host 'Crafty will restart. Stop its game servers in the web panel, then press Enter' }
}
if ($Select -contains 'pufferpanel') {
  $web = '8080'; $sftp = '5657'; $curWeb = ''; $curSftp = ''
  $rule = @(Get-FwPorts 'pufferpanel'); if ($rule.Count -eq 1) { $web = $curWeb = $rule[0] }
  $rule = @(Get-FwPorts 'pufferpanel-sftp'); if ($rule.Count -eq 1) { $sftp = $curSftp = $rule[0] }
  $PufferPort = Resolve-Port 'PufferPanel (web)' $PufferPort $web $curWeb '-PufferPort'
  $PufferSftpPort = Resolve-Port 'PufferPanel SFTP' $PufferSftpPort $sftp $curSftp '-PufferSftpPort'
}
if ($Select -contains 'amp') {
  $rule = @(Get-FwPorts 'amp')
  $web = '8080'; $curWeb = ''
  if ($rule.Count -eq 1) { $web = $curWeb = $rule[0] }
  $AmpPort = Resolve-Port 'AMP (web)' $AmpPort $web $curWeb '-AmpPort'
}

# create only when missing: -Force would empty it and lose earlier logins
if (-not (Test-Path $CredFile)) { New-Item -ItemType File -Path $CredFile | Out-Null }
Cred "# $Brand panel installer - $(Get-Date -Format s) - keep this file private"
icacls $CredFile /inheritance:r /grant:r 'Administrators:F' 'SYSTEM:F' | Out-Null

$fwPorts = [ordered]@{}
if ($Select -contains 'java')        { Install-Java }
if ($Select -contains 'crafty')      { Install-Crafty; $fwPorts['crafty'] = @($CraftyPort) }
if ($Select -contains 'pufferpanel') {
  Open-Page 'PufferPanel' 'https://docs.pufferpanel.com/' "Follow the Windows section of the docs. In its config.json set web.host to 0.0.0.0:$PufferPort and daemon.sftp.host to 0.0.0.0:$PufferSftpPort."
  $fwPorts['pufferpanel'] = @($PufferPort); $fwPorts['pufferpanel-sftp'] = @($PufferSftpPort)
  Cred "== PufferPanel =="; Cred "URL after install: http://${ServerIp}:$PufferPort (SFTP $PufferSftpPort)"
}
if ($Select -contains 'amp') {
  Open-Page 'AMP' 'https://cubecoders.com/AMP' "Download the Windows installer, enter your licence key and use web port $AmpPort."
  $fwPorts['amp'] = @($AmpPort)
  Cred "== AMP =="; Cred "URL after install: http://${ServerIp}:$AmpPort"
}
if ($Select -contains 'wsl')         { Install-Wsl }
foreach ($name in $fwPorts.Keys) {   # a rule we made earlier follows the new port even without "firewall"
  if (($Select -contains 'firewall') -or @(Get-FwPorts $name).Count) { Open-Fw $name $fwPorts[$name]; Ok "Firewall: $name -> $($fwPorts[$name] -join ', ')" }
}
if ($Select -contains 'firewall') {
  Open-Fw 'Game servers' @($GamePorts) $GamePortsGiven
  Ok "Firewall rules added (game ports: $((Get-FwPorts 'Game servers') -join ', '))"
}

Write-Host ''
Write-Host "$Brand - done" -ForegroundColor Green
Write-Host "Logins: $CredFile (admins only, delete after saving them)"
