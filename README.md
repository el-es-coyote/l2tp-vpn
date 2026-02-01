# L2TP/IPsec VPN Manager

A bash script to install, configure, and manage L2TP/IPsec VPN connections on Ubuntu/Debian systems.

## Features

- Interactive setup with credential prompts
- Connect/disconnect with simple commands
- SSH connection preservation (auto-detects and protects SSH sessions)
- Configurable keepalive/watchdog interval
- Auto-reconnect on connection drop
- Systemd service for boot persistence
- Colored status output with connectivity tests
- Secure credential storage
- Clean uninstall option

## Requirements

- Ubuntu 20.04+ or Debian 10+
- Root access
- L2TP/IPsec VPN server with PSK authentication

## Quick Start

```bash
# Download
curl -O https://raw.githubusercontent.com/el-es-coyote/l2tp-vpn/main/l2tp-vpn.sh
chmod +x l2tp-vpn.sh

# Install (interactive)
sudo ./l2tp-vpn.sh install

# Connect
sudo ./l2tp-vpn.sh open
```

## Installation

During installation, the script will prompt for:

```
VPN Server (IP or hostname):
> vpn.example.com

Pre-Shared Key (PSK/Secret):
> ********

Username:
> myuser

Password:
> ********

Keepalive period in minutes (default: 2):
> 5
```

## Usage

```bash
# Install and configure VPN
sudo ./l2tp-vpn.sh install

# Connect to VPN
sudo ./l2tp-vpn.sh open

# Check status
sudo ./l2tp-vpn.sh status

# Disconnect
sudo ./l2tp-vpn.sh close

# Remove VPN completely
sudo ./l2tp-vpn.sh uninstall
```

## Commands

| Command | Aliases | Description |
|---------|---------|-------------|
| `install` | `setup`, `configure` | Install packages and configure VPN |
| `open` | `connect`, `start`, `up` | Connect to VPN |
| `close` | `disconnect`, `stop`, `down` | Disconnect from VPN |
| `status` | `info` | Show connection status |
| `uninstall` | `remove` | Remove all configuration |

## Files Created

| File | Purpose |
|------|---------|
| `/etc/l2tp-vpn/config` | Stored credentials (root only) |
| `/etc/l2tp-vpn/ssh-route` | Preserved SSH route info |
| `/etc/ipsec.conf` | IPsec configuration |
| `/etc/ipsec.secrets` | PSK secret |
| `/etc/xl2tpd/xl2tpd.conf` | L2TP daemon configuration |
| `/etc/ppp/options.l2tpd.client` | PPP options |
| `/etc/systemd/system/l2tp-vpn.service` | Systemd service |
| `/usr/local/bin/l2tp-watchdog.sh` | Auto-reconnect script |
| `/etc/cron.d/l2tp-watchdog` | Cron job |

## Packages Installed

- `xl2tpd` - L2TP daemon
- `strongswan` - IPsec implementation
- `ppp` - Point-to-Point Protocol

## Status Output

```
========================================
  L2TP/IPsec VPN Manager
========================================

Configuration:
───────────────────────────────────────
  Server:    vpn.example.com
  User:      myuser
  Keepalive: 5 min

VPN Status:
───────────────────────────────────────
✓ PPP Interface: UP
  Local IP:  10.0.0.5
  Peer IP:   10.0.0.1

✓ IPsec Tunnel: ESTABLISHED

Services:
───────────────────────────────────────
✓ strongswan-starter: running
✓ xl2tpd: running

Connectivity Test:
───────────────────────────────────────
✓ External IP: 203.0.113.50
```

## Auto-Reconnect

The watchdog checks the PPP interface at the configured keepalive interval and automatically reconnects if the connection drops.

View logs:
```bash
cat /var/log/l2tp-watchdog.log
```

Disable:
```bash
sudo rm /etc/cron.d/l2tp-watchdog
```

## SSH Protection

The script automatically detects SSH sessions and adds a static route to preserve connectivity when VPN connects. This prevents SSH disconnection when the default route changes.

Check preserved route:
```bash
cat /etc/l2tp-vpn/ssh-route
```

## Troubleshooting

### VPN won't connect

Check IPsec:
```bash
sudo ipsec statusall
```

Check xl2tpd logs:
```bash
journalctl -u xl2tpd -n 30
```

Check PPP logs:
```bash
grep ppp /var/log/syslog | tail -30
```

### Authentication failures

Re-run install to update credentials:
```bash
sudo ./l2tp-vpn.sh install
```

### IPsec negotiation fails

The script uses Windows-compatible cipher settings:
- IKE: `aes256-sha1-modp1024`, `aes128-sha1-modp1024`, `3des-sha1-modp1024`
- ESP: `aes256-sha1`, `aes128-sha1`, `3des-sha1`

If your server requires different ciphers, edit `/etc/ipsec.conf` after installation.

### Reconfigure existing installation

Run install again:
```bash
sudo ./l2tp-vpn.sh install
```

It will detect existing configuration and ask if you want to reconfigure.

## Security Notes

- Credentials are stored with `600` permissions (root only)
- PSK and password inputs are hidden during entry
- All sensitive files are restricted to root access

## Compatibility

Tested on:
- Ubuntu 20.04 LTS
- Ubuntu 22.04 LTS
- Ubuntu 24.04 LTS
- Debian 10 (Buster)
- Debian 11 (Bullseye)
- Debian 12 (Bookworm)

## License

MIT License. See [LICENSE](LICENSE) file.

## Contributing

Pull requests welcome. For major changes, please open an issue first.
