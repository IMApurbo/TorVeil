#!/usr/bin/env bash
# Author: IMApurbo (https://github.com/IMApurbo)
# TorVeil installer:  sudo ./install.sh        remove:  sudo torveil --uninstall
set -e
[[ $EUID -eq 0 ]] || exec sudo bash "$0" "$@"

need=()
command -v tor      >/dev/null || need+=(tor)
command -v curl     >/dev/null || need+=(curl)
command -v iptables >/dev/null || need+=(iptables)
command -v ss       >/dev/null || need+=(iproute2)
if ((${#need[@]})); then
    echo "Installing: ${need[*]}"
    apt-get update -qq && apt-get install -y "${need[@]}"
fi

tmp=$(mktemp)
cat > "$tmp" <<'TORVEIL_EOF'
#!/usr/bin/env bash
# TorVeil - system-wide Tor routing (TCP + DNS) for Kali Linux
# Author: IMApurbo (https://github.com/IMApurbo)

VERSION="1.2"
AUTHOR="IMApurbo"
TRANS_PORT=9040; DNS_PORT=9053; SOCKS_PORT=9050
VIRT_NET="10.192.0.0/10"
LAN_NETS="10.0.0.0/8 172.16.0.0/12 192.168.0.0/16"
ALLOW_LAN=1
CHAIN="TORSYS"               # same names as torsys.sh, so either one can stop it
TORRC="/etc/tor/torrc"
STATE="/var/lib/torsys"
SERVICE="tor@default"
LOG="/var/log/torveil.log"

R=$'\e[31m'; G=$'\e[32m'; Y=$'\e[33m'; C=$'\e[36m'; M=$'\e[35m'; D=$'\e[2m'; B=$'\e[1m'; N=$'\e[0m'
[[ -t 1 ]] || { R=; G=; Y=; C=; M=; D=; B=; N=; }

usage() {
    cat <<EOF
TorVeil $VERSION - route your whole system through Tor
Author: $AUTHOR (https://github.com/$AUTHOR)

Usage: torveil [option]        (no option = interactive menu)
  -s, --start        start Tor routing
  -x, --stop         stop Tor routing
  -t, --status       show status and current IP location
  -n, --new          new identity (new circuits)
  -l, --lookup [IP]  locate an IP (default: your current one)
  -w, --watch        live status, refreshes every 20s
      --no-lan       also block the local network (use with -s)
      --uninstall    stop and remove TorVeil
  -h, --help         this help
  -v, --version      version
EOF
}

ipt()  { iptables  -w "$@"; }
ipt6() { ip6tables -w "$@"; }
rules_on() { ipt -t nat -C OUTPUT -j "$CHAIN" 2>/dev/null; }
tor_on()   { systemctl is-active --quiet "$SERVICE"; }

# run "message" function : animated spinner while the function works
run() {
    local msg=$1 frames='|/-\' i=0 pid rc; shift
    "$@" >>"$LOG" 2>&1 &
    pid=$!
    while [[ -t 1 ]] && kill -0 $pid 2>/dev/null; do
        printf '\r %s%s%s %s' "$C" "${frames:i++%4:1}" "$N" "$msg"
        sleep 0.1
    done
    wait $pid; rc=$?
    if ((rc == 0)); then printf '\r %s✔%s %s\e[K\n' "$G" "$N" "$msg"
    else printf '\r %s✘%s %s\e[K\n' "$R" "$N" "$msg"; fi
    return $rc
}

banner() {
    local line
    while IFS= read -r line; do
        printf '%s%s%s\n' "$M$B" "$line" "$N"
        [[ -n $1 ]] && sleep 0.07
    done <<'EOF'
 _____         __     __   _ _
|_   _|__  _ __\ \   / /__(_) |
  | |/ _ \| '__|\ \ / / _ \ | |
  | | (_) | |    \ V /  __/ | |
  |_|\___/|_|     \_/ \___|_|_|
EOF
    echo "${D} system-wide Tor switch  v$VERSION  by $AUTHOR${N}"
}

configure_tor() {
    sed -i '/^# BEGIN TORSYS$/,/^# END TORSYS$/d' "$TORRC"
    cat >> "$TORRC" <<EOF

# BEGIN TORSYS
VirtualAddrNetworkIPv4 $VIRT_NET
AutomapHostsOnResolve 1
TransPort 127.0.0.1:$TRANS_PORT
DNSPort 127.0.0.1:$DNS_PORT
# END TORSYS
EOF
}

port_pids() { ss -H -lntup "sport = :$1" 2>/dev/null | grep -oP 'pid=\K[0-9]+' | sort -u; }

free_ports() {
    local port pid
    systemctl stop "$SERVICE" tor 2>/dev/null
    for port in $SOCKS_PORT $TRANS_PORT $DNS_PORT; do
        for pid in $(port_pids $port); do
            ((pid > 1)) || continue
            echo "Port $port used by $(ps -o comm= -p "$pid") (PID $pid), stopping it"
            kill "$pid"
        done
        sleep 1
        for pid in $(port_pids $port); do ((pid > 1)) && kill -9 "$pid"; done
        sleep 1
        [[ -z $(port_pids $port) ]] || { echo "Port $port is still busy"; return 1; }
    done
    systemctl reset-failed "$SERVICE" 2>/dev/null
    return 0
}

start_tor() { systemctl start "$SERVICE"; }

wait_for_tor() {
    local i
    for i in {1..30}; do
        curl -s --max-time 15 --socks5-hostname "127.0.0.1:$SOCKS_PORT" \
            https://check.torproject.org/api/ip | grep -q '"IsTor":true' && return 0
        sleep 2
    done
    return 1
}

set_dns() {
    mkdir -p "$STATE"
    [[ -e $STATE/resolv.conf || -L $STATE/resolv.conf ]] || cp -a /etc/resolv.conf "$STATE/resolv.conf"
    rm -f /etc/resolv.conf
    echo "nameserver 127.0.0.1" > /etc/resolv.conf
}

restore_dns() {
    [[ -e $STATE/resolv.conf || -L $STATE/resolv.conf ]] || return 0
    rm -f /etc/resolv.conf
    cp -a "$STATE/resolv.conf" /etc/resolv.conf && rm -f "$STATE/resolv.conf"
}

remove_rules() {
    local t
    for t in nat filter; do
        while ipt -t $t -D OUTPUT -j "$CHAIN" 2>/dev/null; do :; done
        ipt -t $t -F "$CHAIN" 2>/dev/null; ipt -t $t -X "$CHAIN" 2>/dev/null
    done
    while ipt  -D FORWARD -j REJECT -m comment --comment torsys 2>/dev/null; do :; done
    while ipt6 -D FORWARD -j REJECT -m comment --comment torsys 2>/dev/null; do :; done
    while ipt6 -D OUTPUT -j "$CHAIN" 2>/dev/null; do :; done
    ipt6 -F "$CHAIN" 2>/dev/null; ipt6 -X "$CHAIN" 2>/dev/null
    return 0
}

apply_rules() (
    set -e
    uid=$(id -u debian-tor)
    ipt -t nat -N "$CHAIN"
    ipt -t nat -A "$CHAIN" -m owner --uid-owner "$uid" -j RETURN
    ipt -t nat -A "$CHAIN" -p udp --dport 53 -j REDIRECT --to-ports $DNS_PORT
    ipt -t nat -A "$CHAIN" -p tcp --dport 53 -j REDIRECT --to-ports $DNS_PORT
    ipt -t nat -A "$CHAIN" -p tcp -d $VIRT_NET --syn -j REDIRECT --to-ports $TRANS_PORT
    ipt -t nat -A "$CHAIN" -d 127.0.0.0/8 -j RETURN
    if ((ALLOW_LAN)); then
        for n in $LAN_NETS; do ipt -t nat -A "$CHAIN" -d "$n" -j RETURN; done
    fi
    ipt -t nat -A "$CHAIN" -p tcp --syn -j REDIRECT --to-ports $TRANS_PORT

    ipt -N "$CHAIN"
    ipt -A "$CHAIN" -m owner --uid-owner "$uid" -j ACCEPT
    ipt -A "$CHAIN" -d 127.0.0.0/8 -j ACCEPT
    ipt -A "$CHAIN" -p udp --sport 68 --dport 67 -j ACCEPT
    if ((ALLOW_LAN)); then
        for n in $LAN_NETS; do ipt -A "$CHAIN" -d "$n" -j ACCEPT; done
    fi
    ipt -A "$CHAIN" -j REJECT

    ipt6 -N "$CHAIN"
    ipt6 -A "$CHAIN" -o lo -j ACCEPT
    ipt6 -A "$CHAIN" -j REJECT

    ipt -t nat -I OUTPUT 1 -j "$CHAIN"
    ipt  -I OUTPUT 1 -j "$CHAIN"
    ipt6 -I OUTPUT 1 -j "$CHAIN"
    ipt  -I FORWARD 1 -j REJECT -m comment --comment torsys
    ipt6 -I FORWARD 1 -j REJECT -m comment --comment torsys
)

start() {
    rules_on && { echo " Already active."; return 0; }
    run "Freeing Tor ports" free_ports && run "Writing Tor config" configure_tor &&
    run "Starting Tor" start_tor && run "Connecting to the Tor network" wait_for_tor ||
        { echo "${R} Failed. Firewall unchanged. See $LOG and journalctl -u $SERVICE${N}"; return 1; }
    remove_rules
    if run "Applying firewall rules" apply_rules && run "Redirecting DNS" set_dns; then
        echo "${G}${B} You are now routed through Tor.${N}"
    else
        stop; return 1
    fi
}

stop() {
    run "Removing firewall rules" remove_rules
    run "Restoring DNS" restore_dns
    sed -i '/^# BEGIN TORSYS$/,/^# END TORSYS$/d' "$TORRC"
    run "Stopping Tor" systemctl stop "$SERVICE"
    echo "${Y} Tor routing disabled. Traffic is now DIRECT.${N}"
}

newid() {
    rules_on || { echo " Not active. Start it first."; return 1; }
    run "Closing old circuits" free_ports && run "Starting Tor" start_tor &&
    run "Building new circuits" wait_for_tor
}

# value of a JSON string field, with control characters removed
field() { grep -oP "\"$1\":\s*\"\K[^\"]*" <<<"$2" | head -n1 | tr -d '[:cntrl:]'; }

lookup() {
    local target=$1 json loc
    if [[ -n $target && ! $target =~ ^[0-9a-fA-F.:]+$ ]]; then echo " Invalid IP."; return 1; fi
    json=$(curl -s --max-time 12 "https://ipinfo.io/${target:+$target/}json")
    [[ -n $(field ip "$json") ]] || { lookup_backup "$target" && return 0; }
    [[ -n $(field ip "$json") ]] || { echo " ${Y}Location unavailable (offline or rate limited).${N}"; return 1; }
    loc=$(field loc "$json")
    printf ' %-9s %s\n' "IP" "$B$(field ip "$json")$N" \
        "City" "$(field city "$json")" "Region" "$(field region "$json")" \
        "Country" "$(field country "$json")" "Network" "$(field org "$json")" \
        "Timezone" "$(field timezone "$json")" "Coords" "$loc"
    [[ $loc == *,* ]] && echo " Map       https://www.openstreetmap.org/?mlat=${loc%,*}&mlon=${loc#*,}#map=6/${loc%,*}/${loc#*,}"
}

is_ip() { [[ $1 =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ || ( $1 == *:*:* && $1 =~ ^[0-9a-fA-F:]{3,39}$ ) ]]; }

# Tor can use a different exit per connection, so ask several sites
exit_report() {
    local url ip first=
    echo " Exit IP seen by each site:"
    for url in https://api.ipify.org https://icanhazip.com https://checkip.amazonaws.com; do
        ip=$(curl -fs --max-time 10 "$url" | tr -d '[:space:]')
        is_ip "$ip" || ip=
        printf '   %-28s %s\n' "${url#https://}" "${ip:-no answer}"
        [[ -n $first ]] || first=$ip
    done
    echo " Location of $first (first answer):"
    [[ -n $first ]] && lookup "$first"
}

lookup_backup() {
    local json
    json=$(curl -s --max-time 12 "https://ipwho.is/$1")
    grep -qE '"success": ?true' <<<"$json" || return 1
    printf ' %-9s %s\n' "IP" "$B$(field ip "$json")$N" \
        "City" "$(field city "$json")" "Region" "$(field region "$json")" \
        "Country" "$(field country "$json")" "Network" "$(field org "$json")"
}

status() {
    local check
    echo "${D} ------------------------------------------${N}"
    if rules_on && tor_on; then echo " Routing   ${G}● ON${N}"
    elif rules_on; then echo " Routing   ${R}● BROKEN (Tor down, traffic blocked. Stop it.)${N}"
    else echo " Routing   ${R}○ OFF${N}"; fi
    if tor_on; then echo " Service   ${G}running${N}"; else echo " Service   stopped"; fi
    check=$(curl -s --max-time 15 https://check.torproject.org/api/ip)
    if grep -q '"IsTor":true' <<<"$check"; then echo " Verified  ${G}using Tor${N}"
    elif [[ -n $check ]]; then echo " Verified  ${Y}NOT using Tor${N}"
    else echo " Verified  no connection"; fi
    echo "${D} ------------------------------------------${N}"
    exit_report
    echo "${D} ------------------------------------------${N}"
}

menu() {
    local key ip first=1 redraw=1
    while true; do
        if ((redraw)); then clear; banner $first; first=; status; fi
        redraw=1
        echo
        if rules_on; then echo " ${R}[1]${N} Stop"; else echo " ${G}[1]${N} Start"; fi
        echo " [2] New identity"
        echo " [3] Look up an IP"
        echo " [4] Live watch"
        echo " [r] Refresh"
        echo " [0] Quit (keeps current state)"
        printf ' torveil > '
        read -rsn1 key || break
        echo "$key"
        case $key in
            1) if rules_on; then stop; else start; fi
               if (($? == 0)); then sleep 1.5; else redraw=0; fi ;;
            2) if newid; then sleep 1.5; else redraw=0; fi ;;
            3) read -rp " IP (blank = current): " ip; lookup "$ip"; redraw=0 ;;
            4) watch_mode ;;
            r|R) ;;
            0|q) break ;;
            *) redraw=0 ;;
        esac
    done
}

watch_mode() (
    trap 'exit 0' INT
    while true; do
        clear; banner; status
        echo "${D} refreshing every 20s, Ctrl+C to leave${N}"
        sleep 20
    done
)

action=menu; target=
while (($#)); do
    case $1 in
        -s|--start)  action=start ;;
        -x|--stop)   action=stop ;;
        -t|--status) action=status ;;
        -n|--new)    action=newid ;;
        -w|--watch)  action=watch ;;
        -l|--lookup) action=lookup
                     if [[ -n $2 && $2 != -* ]]; then target=$2; shift; fi ;;
        --no-lan)    ALLOW_LAN=0 ;;
        --uninstall) action=uninstall ;;
        -h|--help)   usage; exit 0 ;;
        -v|--version) echo "TorVeil $VERSION by $AUTHOR"; exit 0 ;;
        *) echo "Unknown option: $1"; usage; exit 1 ;;
    esac
    shift
done

[[ $EUID -eq 0 ]] || exec sudo "$0" $(
    case $action in
        start) echo --start ;; stop) echo --stop ;; status) echo --status ;;
        newid) echo --new ;; watch) echo --watch ;; uninstall) echo --uninstall ;;
        lookup) echo --lookup "$target" ;;
    esac
    ((ALLOW_LAN)) || echo --no-lan
)

# after a reboot the rules are gone, so restore the old DNS config
rules_on || restore_dns

case $action in
    menu)   menu ;;
    start)  start ;;
    stop)   stop ;;
    status) status ;;
    newid)  newid ;;
    watch)  watch_mode ;;
    lookup) lookup "$target" ;;
    uninstall) stop; rm -f /usr/local/bin/torveil "$LOG"; echo " TorVeil removed." ;;
esac
TORVEIL_EOF

install -m 755 "$tmp" /usr/local/bin/torveil
rm -f "$tmp"
echo "Installed. Run: torveil   (help: torveil --help)"
