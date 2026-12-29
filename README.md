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
Extras asked in the menu (each y/n): Nginx + Let's Encrypt SSL, firewall (UFW / firewalld), Fail2ban, Docker, Java 8/17/21 (Temurin on Debian/Ubuntu, OpenJDK on Rocky/Alma), swap, daily backups.

Logins and DB passwords go to `/root/mcdevs-panel-credentials.txt` (root only). Log: `/var/log/mcdevs-panel-install.log`.

## Rules baked in
- Wings and Pelican Wings can't share a server (ports 8080/2022). Wings, PufferPanel and AMP all default to 8080, so max one of them per server.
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
```
Pterodactyl/Pelican/Wings are Linux-only; the `wsl` option sets up WSL2 + Ubuntu 24.04 with systemd and prints the command to run `install.sh` inside it. Testing only.

## Status
Written and syntax-checked, **not yet run on a fresh VPS**. Test each panel on a throwaway VPS (Ubuntu 24.04, Debian 12, Rocky 9 at least) before using it on a client server.

## Managing an existing server (`mcdevs-panel`)
After the first install the script is saved as `/usr/local/sbin/mcdevs-panel`. Running it with no arguments detects what is installed and opens a menu.

- `mcdevs-panel status` - installed panels and whether they are running
- `mcdevs-panel user add|delete|password|email|2fa|list [pterodactyl|pelican]`
- `mcdevs-panel update <pterodactyl|pelican|wings|pelican-wings|crafty|pufferpanel|all>`
- `mcdevs-panel backup`, `mcdevs-panel self-update`

Notes:
- Install asks for a master admin (username, first/last name, password). Flags: `--admin-user`, `--admin-first`, `--admin-last`; password via prompt or env `MCDEVS_ADMIN_PASS`.
- Pelican creates its master admin in the browser installer (no CLI first-admin command is documented).
- Neither Pterodactyl nor Pelican has an artisan command for changing a password or email, so those two actions write to the panel database through its own Laravel bootstrap. Add/delete/2FA use the documented `p:user:*` commands.
- PufferPanel: only `user add` is documented. Crafty: manage users in its web UI.
- Ubuntu 26.04: Pterodactyl officially supports PHP 8.2/8.3 only, but 26.04 ships PHP 8.5. Use Pelican (PHP 8.4/8.5) there.
- A panel that is already installed cannot be installed again (it would reset its keys and database).
