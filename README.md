# 🧅 TorVeil

**A system-wide Tor switch for Kali Linux.** Route your machine’s TCP and DNS traffic through Tor with one key press, without configuring a proxy for each app.

![Platform](https://img.shields.io/badge/platform-Kali%20Linux-557C94)
![Shell](https://img.shields.io/badge/shell-Bash-4EAA25)
![Version](https://img.shields.io/badge/version-1.2-blueviolet)

## ✨ Features

- One-key start and stop, with an animated interactive menu
- Transparent proxying of TCP and DNS through Tor
- Kill switch: other outbound traffic is rejected while routing is on, including IPv6
- Exit IP as seen by several sites, with approximate location
- IP lookup, new identity and live watch mode
- Frees Tor’s ports automatically if another process holds them

## 📦 Installation

```bash
git clone https://github.com/IMApurbo/TorVeil.git
cd TorVeil
chmod +x install.sh
sudo ./install.sh
```

The installer adds missing dependencies (`tor`, `curl`, `iptables`, `iproute2`) and installs the `torveil` command to `/usr/local/bin`.

## 🚀 Usage

Run `torveil` for the menu, or use a flag:

| Flag | Action |
|---|---|
| `-s`, `--start` | Start Tor routing |
| `-x`, `--stop` | Stop Tor routing |
| `-t`, `--status` | Show status, exit IP and location |
| `-n`, `--new` | Request new circuits |
| `-l`, `--lookup [IP]` | Locate an IP address |
| `-w`, `--watch` | Refresh status every 20 seconds |
| `--no-lan` | Block the local network too (use with `-s`) |
| `--uninstall` | Stop routing and remove TorVeil |
| `-h`, `--help` | Show help |
| `-v`, `--version` | Show version |

## ⚙️ How it works

TorVeil adds its own `iptables` chains that redirect DNS to Tor’s `DNSPort` (9053) and TCP to its `TransPort` (9040). It adds a marked block to `/etc/tor/torrc`, points `/etc/resolv.conf` at localhost, and undoes these changes when you stop it.

## ⚠️ Limitations

- **This is not Tor Browser.** It doesn’t protect against browser fingerprinting, cookies, WebRTC or logged-in accounts.
- UDP (other than DNS and DHCP) and ping are blocked.
- The local network stays direct unless you use `--no-lan`.
- Different sites may see different exit IPs.
- Routing doesn’t persist across reboots. Run `torveil` once after a reboot to restore your DNS settings.
- Starting it over a remote SSH connection from outside your LAN will cut you off.
- A process with root access can change the firewall rules.

Location lookups use [ipinfo.io](https://ipinfo.io) and [ipwho.is](https://ipwho.is). Exit IP checks contact ipify, icanhazip, AWS and the Tor Project.

## 🛠️ Troubleshooting

```bash
cat /var/log/torveil.log
sudo journalctl -u tor@default -n 30 --no-pager
```

## 📜 Disclaimer

Use TorVeil only for lawful purposes. No tool can guarantee anonymity. This project is not affiliated with or endorsed by the Tor Project.

## 👤 Author

[**IMApurbo**](https://github.com/IMApurbo)
