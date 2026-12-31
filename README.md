# Minecraft Devs - Game Panel Installer

One script per OS family. Both ask what you want, then install it.

| File | Where | Panels |
|---|---|---|
| `install.sh` | Ubuntu 22.04/24.04, Debian 11/12, Rocky/AlmaLinux 8/9 | Pterodactyl, Wings, Pelican, Pelican Wings, Crafty, PufferPanel, AMP |
| `install.ps1` | Windows Server (elevated PowerShell) | Crafty (native), PufferPanel/AMP (opens official page), Java, firewall, WSL2 route for Pterodactyl/Pelican |

## Linux
```bash
sudo bash install.sh                       # interactive menu
sudo bash install.sh --panels pterodactyl,wings --domain panel.example.com \
  --email me@example.com --ssl --firewall --fail2ban --java 17,21 --swap 2 --backups --yes
sudo mcdevs-panel update pterodactyl       # later: update a panel
sudo mcdevs-panel backup                   # later: backup now (also runs daily 03:30)
```
Extras asked in the menu (each y/n): Nginx + Let's Encrypt SSL, firewall (UFW / firewalld), Fail2ban, Docker, Java 8/17/21/25 (Temurin on Debian/Ubuntu, OpenJDK on Rocky/Alma), swap, daily backups.

Logins and DB passwords go to `/root/mcdevs-panel-credentials.txt` (root only). Log: `/var/log/mcdevs-panel-install.log`.

## VPS packages (match the Fiverr gig)
```bash
sudo bash install.sh --package quick  --game paper --accept-eula            # game server, firewall, Fail2ban, SSH hardening
sudo bash install.sh --package secure --game fabric --accept-eula           # + auto-restart on crash/reboot, daily backups
sudo bash install.sh --package panel  --game paper --accept-eula --domain panel.example.com --email me@example.com
                                                                            # + Pterodactyl + Wings with SSL, handover guide
```
Games: `paper folia velocity purpur fabric forge neoforge spigot bukkit bungeecord rust palworld valheim cs2 fivem custom`.
Flags: `--name`, `--game-version`, `--ram` (GB), `--mods`, `--gslt` (CS2), `--fivem-key`, `--ssh-keys-only`. Minecraft needs `--accept-eula`.
The handover guide is written to `/root/mcdevs-handover.md`.

- Password login stays on unless an SSH key exists and you confirm keys-only (or pass `--ssh-keys-only`).
- One server per default port: a second server using the same port is refused.
- BungeeCord listens on its default port 25577.
- Every server runs as its own user (`mcg-NAME`, name up to 28 characters), so one server cannot touch another's files.
- Server passwords and the CS2 token are passed to Rust, Valheim and CS2 on their command line. Game servers cannot see each other's processes (needs systemd 247+, so not on Rocky/Alma 8), but **any login user on the VPS can**. Give shell access only to people you trust with them.

```bash
sudo mcdevs-panel game list
sudo mcdevs-panel game start|stop|restart|logs|console|update|backup NAME
sudo mcdevs-panel game restore NAME FILE
sudo mcdevs-panel game addmod NAME https://example.com/file.jar     # Minecraft plugin or mod
```
Backups include worlds and game data; the server is stopped during the copy and started again. Daily at 04:00.

## Rules baked in
- Wings and Pelican Wings can't share a server (same program and service).
- The installer asks which IP (list of the VPS addresses) and which ports to use. Flags: `--ip`, `--port`, `--port-NAME`, `--wings-port`, `--sftp-port`. A port that is busy or taken twice is refused.
- With SSL a panel stays on 80/443. The chosen IP is used in links and node settings; services still listen on all addresses.
- Wings ports are only opened in the firewall: enter the same Daemon/SFTP port in the panel's node settings. AMP stays on 8080.
- Two panels on one server: the second needs its own domain (`--domain-pelican pelican.example.com`).
- SSL is only attempted when the domain's DNS already points at the server; otherwise the panel stays on http and the exact `certbot` command is printed.
- Pelican: files + Nginx + queue are set up; you create the admin in the browser at `/installer` (DB details are in the credentials file).
- Wings: installed and enabled but not started; create the node in the panel, paste `config.yml`, then `systemctl start wings`.
- AMP's installer is interactive (licence key); it is skipped with `--yes` and the command is printed.
- Crafty behind a domain is proxied to its local self-signed HTTPS port, so the proxy skips certificate checks for `127.0.0.1` only.

## Windows
```powershell
powershell -ExecutionPolicy Bypass -File .\install.ps1
powershell -ExecutionPolicy Bypass -File .\install.ps1 -Select java,firewall,crafty -Java 17,21 -Yes
powershell -ExecutionPolicy Bypass -File .\install.ps1 -Uninstall script    # or crafty
powershell -ExecutionPolicy Bypass -File .\install.ps1 -Backup              # Crafty backup now
powershell -ExecutionPolicy Bypass -File .\install.ps1 -ScheduleBackup      # every night at 04:00
powershell -ExecutionPolicy Bypass -File .\install.ps1 -Update              # back up, then update Crafty
```
Backup and update cover **Crafty only** (PufferPanel and AMP have their own tools). Backups go to `%ProgramData%\mcdevs\backups` (7 kept). They are copied while Crafty runs: stop the game servers first for a guaranteed clean world copy. `-Update` refuses while game servers are running. The VPS packages above are Linux-only.
It asks which IP to use in links and which ports (flags: `-Ip`, `-CraftyPort`, `-PufferPort`, `-PufferSftpPort`, `-AmpPort`). Crafty's port is applied; PufferPanel and AMP ports are only opened in the firewall, set the same number in that program. `-Uninstall script` removes the installer's firewall rules and saved logins (each asked), panels stay.
Pterodactyl/Pelican/Wings are Linux-only; the `wsl` option sets up WSL2 + Ubuntu 24.04 with systemd and prints the command to run `install.sh` inside it. Testing only.

## Status
**Not yet run on a real VPS.** Linux was tested only in local containers (Ubuntu 24.04, Debian 12, Rocky 9).

| What | Result |
|---|---|
| Paper, Folia, Purpur, Forge, NeoForge, Spigot, Velocity (Ubuntu) | installed and listening |
| Fabric and BungeeCord side by side (Debian) | separate users, no access to each other's files |
| Backup, restore, addmod, same-port refusal, auto-restart after a crash and a container reboot (Debian) | worked |
| Valheim (Rocky) | installed through SteamCMD; query port 2457 listening, game port 2456 not checked |
| `game update` | not tested |
| FiveM (Rocky) | installs; not confirmed running (needs a real licence key) |
| Rust, Palworld, CS2, Bukkit, custom | not tested |
| Panel package and the other panels | **not tested** (one Panel run stopped halfway when the test PC ran out of memory) |
| Real SSL, public ports, VPS reboot, SSH keys-only login | not tested |
| Windows backup/restore | tested on a fake folder only; scheduling, update and folder locking not run as admin |

Test on a throwaway VPS before using it on a client server.

## Managing an existing server (`mcdevs-panel`)
After the first install the script is saved as `/usr/local/sbin/mcdevs-panel`. Running it with no arguments detects what is installed and opens a menu.

- `mcdevs-panel status` - installed panels and whether they are running
- `mcdevs-panel user add|delete|password|email|2fa|list [pterodactyl|pelican]`
- `mcdevs-panel update <pterodactyl|pelican|wings|pelican-wings|crafty|pufferpanel|all>`
- `mcdevs-panel backup`, `mcdevs-panel self-update`
- `mcdevs-panel uninstall <panel>` removes one panel; `mcdevs-panel uninstall script` removes this tool only (panels keep running)

Notes:
- Install asks for a master admin (username, first/last name, password). Flags: `--admin-user`, `--admin-first`, `--admin-last`; password via prompt or env `MCDEVS_ADMIN_PASS`.
- Pelican creates its master admin in the browser installer (no CLI first-admin command is documented).
- Neither Pterodactyl nor Pelican has an artisan command for changing a password or email, so those two actions write to the panel database through its own Laravel bootstrap. Add/delete/2FA use the documented `p:user:*` commands.
- PufferPanel: only `user add` is documented. Crafty: manage users in its web UI.
- Ubuntu 26.04: Pterodactyl officially supports PHP 8.2/8.3 only, but 26.04 ships PHP 8.5. Use Pelican (PHP 8.4/8.5) there.
- A panel that is already installed cannot be installed again (it would reset its keys and database).
