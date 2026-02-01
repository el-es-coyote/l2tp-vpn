#!/bin/bash
#===============================================================================
# l2tp-vpn.sh - L2TP/IPsec VPN Management Script
# https://github.com/el-es-coyote/l2tp-vpn
#
# Usage: ./l2tp-vpn.sh <command>
#
# Commands:
#   install     - Install packages and configure VPN (prompts for credentials)
#   open        - Connect to VPN
#   close       - Disconnect from VPN
#   status      - Show VPN status
#   uninstall   - Remove VPN configuration
#
#===============================================================================

set -e

CONFIG_FILE="/etc/l2tp-vpn/config"
VPN_CONNECTION="l2tp-vpn"

#-------------------------------------------------------------------------------
# Colors
#-------------------------------------------------------------------------------
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m'

#-------------------------------------------------------------------------------
# Helper Functions
#-------------------------------------------------------------------------------
print_header() {
    echo -e "${BLUE}========================================"
    echo -e "  L2TP/IPsec VPN Manager"
    echo -e "========================================${NC}"
    echo ""
}

print_success() {
    echo -e "${GREEN}✓ $1${NC}"
}

print_error() {
    echo -e "${RED}✗ $1${NC}"
}

print_info() {
    echo -e "${YELLOW}→ $1${NC}"
}

print_prompt() {
    echo -e "${CYAN}$1${NC}"
}

check_root() {
    if [ "$EUID" -ne 0 ]; then
        print_error "This script must be run as root"
        exit 1
    fi
}

load_config() {
    if [ -f "$CONFIG_FILE" ]; then
        source "$CONFIG_FILE"
        return 0
    else
        return 1
    fi
}

save_config() {
    mkdir -p /etc/l2tp-vpn
    cat > "$CONFIG_FILE" << EOF
VPN_SERVER="$VPN_SERVER"
VPN_PSK="$VPN_PSK"
VPN_USER="$VPN_USER"
VPN_PASS="$VPN_PASS"
KEEPALIVE="$KEEPALIVE"
EOF
    chmod 600 "$CONFIG_FILE"
}

preserve_ssh_route() {
    # Get current SSH client IP from SSH_CONNECTION or WHO
    local SSH_CLIENT_IP=""
    
    if [ -n "$SSH_CONNECTION" ]; then
        SSH_CLIENT_IP=$(echo "$SSH_CONNECTION" | awk '{print $1}')
    elif [ -n "$SSH_CLIENT" ]; then
        SSH_CLIENT_IP=$(echo "$SSH_CLIENT" | awk '{print $1}')
    else
        # Try to get from who command
        SSH_CLIENT_IP=$(who -m 2>/dev/null | grep -oP '\(\K[^)]+' | head -1)
    fi
    
    if [ -z "$SSH_CLIENT_IP" ]; then
        print_info "No SSH session detected, skipping route preservation"
        return 0
    fi
    
    # Get current default gateway and interface
    local DEFAULT_GW=$(ip route | grep "^default" | awk '{print $3}' | head -1)
    local DEFAULT_IF=$(ip route | grep "^default" | awk '{print $5}' | head -1)
    
    if [ -z "$DEFAULT_GW" ] || [ -z "$DEFAULT_IF" ]; then
        print_info "Could not detect default gateway"
        return 0
    fi
    
    # Check if route already exists
    if ip route | grep -q "^${SSH_CLIENT_IP}"; then
        print_info "SSH route already exists for $SSH_CLIENT_IP"
        return 0
    fi
    
    # Add static route for SSH client
    print_info "Preserving SSH route: $SSH_CLIENT_IP via $DEFAULT_GW"
    ip route add "${SSH_CLIENT_IP}/32" via "$DEFAULT_GW" dev "$DEFAULT_IF" 2>/dev/null || true
    
    # Save route info for reference
    echo "${SSH_CLIENT_IP}/32 via $DEFAULT_GW dev $DEFAULT_IF" > /etc/l2tp-vpn/ssh-route
}

#-------------------------------------------------------------------------------
# install - Install and configure VPN
#-------------------------------------------------------------------------------
cmd_install() {
    print_header
    
    # Check if already installed
    if [ -f "$CONFIG_FILE" ]; then
        print_info "VPN is already configured."
        echo ""
        load_config
        echo "Current server: $VPN_SERVER"
        echo "Current user:   $VPN_USER"
        echo ""
        read -p "Reconfigure? (y/N): " reconfigure
        if [ "$reconfigure" != "y" ] && [ "$reconfigure" != "Y" ]; then
            echo "Cancelled."
            exit 0
        fi
        echo ""
    fi
    
    echo "Enter VPN credentials:"
    echo "───────────────────────────────────────"
    echo ""
    
    # Prompt for server address
    print_prompt "VPN Server (IP or hostname):"
    read -r VPN_SERVER
    if [ -z "$VPN_SERVER" ]; then
        print_error "Server address is required"
        exit 1
    fi
    
    # Prompt for PSK
    echo ""
    print_prompt "Pre-Shared Key (PSK/Secret):"
    read -rs VPN_PSK
    echo ""
    if [ -z "$VPN_PSK" ]; then
        print_error "PSK is required"
        exit 1
    fi
    
    # Prompt for username
    echo ""
    print_prompt "Username:"
    read -r VPN_USER
    if [ -z "$VPN_USER" ]; then
        print_error "Username is required"
        exit 1
    fi
    
    # Prompt for password
    echo ""
    print_prompt "Password:"
    read -rs VPN_PASS
    echo ""
    if [ -z "$VPN_PASS" ]; then
        print_error "Password is required"
        exit 1
    fi
    
    # Prompt for keepalive period
    echo ""
    print_prompt "Keepalive period in minutes (default: 2):"
    read -r KEEPALIVE
    if [ -z "$KEEPALIVE" ]; then
        KEEPALIVE=2
    fi
    # Validate keepalive is a number
    if ! [[ "$KEEPALIVE" =~ ^[0-9]+$ ]] || [ "$KEEPALIVE" -lt 1 ]; then
        print_error "Keepalive must be a positive number"
        exit 1
    fi
    
    echo ""
    echo "───────────────────────────────────────"
    echo "Server:    $VPN_SERVER"
    echo "User:      $VPN_USER"
    echo "Keepalive: ${KEEPALIVE} minutes"
    echo "───────────────────────────────────────"
    echo ""
    read -p "Proceed with installation? (Y/n): " confirm
    if [ "$confirm" = "n" ] || [ "$confirm" = "N" ]; then
        echo "Cancelled."
        exit 0
    fi
    
    echo ""
    
    # Save configuration
    save_config
    
    # Install packages
    print_info "Installing packages..."
    apt update -qq
    apt install -y xl2tpd strongswan ppp > /dev/null 2>&1 || apt install -y xl2tpd strongswan ppp
    print_success "Packages installed"
    
    # Configure IPsec
    print_info "Configuring IPsec..."
    cat > /etc/ipsec.conf << EOF
config setup
    uniqueids=no
    charondebug="ike 1, knl 1, cfg 0"

conn ${VPN_CONNECTION}
    authby=secret
    type=transport
    keyexchange=ikev1
    left=%defaultroute
    leftprotoport=17/1701
    right=${VPN_SERVER}
    rightprotoport=17/1701
    ike=aes256-sha1-modp1024,aes128-sha1-modp1024,3des-sha1-modp1024!
    esp=aes256-sha1,aes128-sha1,3des-sha1!
    forceencaps=yes
    auto=add
EOF
    
    cat > /etc/ipsec.secrets << EOF
: PSK "${VPN_PSK}"
EOF
    chmod 600 /etc/ipsec.secrets
    print_success "IPsec configured"
    
    # Configure xl2tpd
    print_info "Configuring xl2tpd..."
    mkdir -p /etc/xl2tpd
    cat > /etc/xl2tpd/xl2tpd.conf << EOF
[lac ${VPN_CONNECTION}]
lns = ${VPN_SERVER}
ppp debug = no
pppoptfile = /etc/ppp/options.l2tpd.client
length bit = yes
EOF
    
    mkdir -p /etc/ppp
    cat > /etc/ppp/options.l2tpd.client << EOF
ipcp-accept-local
ipcp-accept-remote
refuse-eap
require-mschap-v2
noccp
noauth
mtu 1280
mru 1280
noipdefault
defaultroute
usepeerdns
connect-delay 5000
name ${VPN_USER}
password ${VPN_PASS}
EOF
    chmod 600 /etc/ppp/options.l2tpd.client
    print_success "xl2tpd configured"
    
    # Create control directory
    mkdir -p /var/run/xl2tpd
    touch /var/run/xl2tpd/l2tp-control
    
    # Create systemd service
    print_info "Creating systemd service..."
    cat > /etc/systemd/system/l2tp-vpn.service << EOF
[Unit]
Description=L2TP VPN Connection
After=network-online.target strongswan-starter.service xl2tpd.service
Wants=network-online.target
Requires=strongswan-starter.service xl2tpd.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStartPre=/bin/sleep 2
ExecStartPre=/usr/sbin/ipsec up ${VPN_CONNECTION}
ExecStartPre=/bin/sleep 2
ExecStart=/bin/sh -c 'echo "c ${VPN_CONNECTION}" > /var/run/xl2tpd/l2tp-control'
ExecStartPost=/bin/sleep 5
ExecStop=/bin/sh -c 'echo "d ${VPN_CONNECTION}" > /var/run/xl2tpd/l2tp-control'
ExecStopPost=/usr/sbin/ipsec down ${VPN_CONNECTION}

[Install]
WantedBy=multi-user.target
EOF
    print_success "Systemd service created"
    
    # Create watchdog for auto-reconnect
    print_info "Creating watchdog (keepalive: ${KEEPALIVE} min)..."
    cat > /usr/local/bin/l2tp-watchdog.sh << 'EOF'
#!/bin/bash
if ! ip link show ppp0 &>/dev/null; then
    echo "$(date): PPP down, reconnecting..." >> /var/log/l2tp-watchdog.log
    systemctl restart l2tp-vpn
fi
EOF
    chmod +x /usr/local/bin/l2tp-watchdog.sh
    echo "*/${KEEPALIVE} * * * * root /usr/local/bin/l2tp-watchdog.sh" > /etc/cron.d/l2tp-watchdog
    print_success "Watchdog configured"
    
    # Reload and enable services
    systemctl daemon-reload
    systemctl enable strongswan-starter xl2tpd > /dev/null 2>&1
    systemctl restart strongswan-starter
    systemctl restart xl2tpd
    
    echo ""
    print_success "Installation complete!"
    echo ""
    echo "Commands:"
    echo "  Connect:    $0 open"
    echo "  Disconnect: $0 close"
    echo "  Status:     $0 status"
}

#-------------------------------------------------------------------------------
# open - Connect to VPN
#-------------------------------------------------------------------------------
cmd_open() {
    print_header
    
    if ! load_config; then
        print_error "VPN not configured. Run: $0 install"
        exit 1
    fi
    
    print_info "Connecting to $VPN_SERVER..."
    
    # Preserve SSH connection by adding static route
    preserve_ssh_route
    
    # Ensure services are running
    systemctl restart strongswan-starter
    systemctl restart xl2tpd
    sleep 2
    
    # Ensure control directory exists
    mkdir -p /var/run/xl2tpd
    touch /var/run/xl2tpd/l2tp-control
    
    # Start IPsec
    print_info "Establishing IPsec tunnel..."
    ipsec restart > /dev/null 2>&1
    sleep 3
    
    if ! ipsec up ${VPN_CONNECTION} 2>&1 | grep -q "established successfully"; then
        ipsec up ${VPN_CONNECTION}
    fi
    sleep 2
    
    # Connect L2TP
    print_info "Connecting L2TP..."
    echo "c ${VPN_CONNECTION}" > /var/run/xl2tpd/l2tp-control
    
    # Wait for connection
    for i in {1..10}; do
        sleep 1
        if ip link show ppp0 &>/dev/null; then
            echo ""
            print_success "VPN connected!"
            echo ""
            cmd_status
            return 0
        fi
        echo -n "."
    done
    
    echo ""
    print_error "VPN connection failed"
    echo ""
    echo "Check logs:"
    echo "  journalctl -u xl2tpd -n 20"
    echo "  grep ppp /var/log/syslog | tail -20"
    return 1
}

#-------------------------------------------------------------------------------
# close - Disconnect from VPN
#-------------------------------------------------------------------------------
cmd_close() {
    print_header
    print_info "Disconnecting VPN..."
    
    # Disconnect L2TP
    if [ -e /var/run/xl2tpd/l2tp-control ]; then
        echo "d ${VPN_CONNECTION}" > /var/run/xl2tpd/l2tp-control 2>/dev/null || true
    fi
    sleep 2
    
    # Stop IPsec
    ipsec down ${VPN_CONNECTION} 2>/dev/null || true
    
    # Verify disconnection
    if ! ip link show ppp0 &>/dev/null; then
        print_success "VPN disconnected"
    else
        print_info "Force stopping PPP interface..."
        ip link set ppp0 down 2>/dev/null || true
        print_success "VPN disconnected"
    fi
}

#-------------------------------------------------------------------------------
# status - Show VPN status
#-------------------------------------------------------------------------------
cmd_status() {
    print_header
    
    if load_config; then
        echo "Configuration:"
        echo "───────────────────────────────────────"
        echo "  Server:    $VPN_SERVER"
        echo "  User:      $VPN_USER"
        echo "  Keepalive: ${KEEPALIVE:-2} min"
        echo ""
    fi
    
    echo "VPN Status:"
    echo "───────────────────────────────────────"
    
    # Check ppp0 interface
    if ip link show ppp0 &>/dev/null; then
        print_success "PPP Interface: UP"
        
        # Get IP addresses
        local LOCAL_IP=$(ip addr show ppp0 2>/dev/null | grep "inet " | awk '{print $2}' | cut -d'/' -f1)
        local PEER_IP=$(ip addr show ppp0 2>/dev/null | grep "peer" | awk '{print $4}' | cut -d'/' -f1)
        
        echo "  Local IP:  ${LOCAL_IP:-N/A}"
        echo "  Peer IP:   ${PEER_IP:-N/A}"
    else
        print_error "PPP Interface: DOWN"
    fi
    
    echo ""
    
    # Check IPsec
    if ipsec status ${VPN_CONNECTION} 2>/dev/null | grep -q "ESTABLISHED"; then
        print_success "IPsec Tunnel: ESTABLISHED"
    else
        print_error "IPsec Tunnel: DOWN"
    fi
    
    echo ""
    
    # Check services
    echo "Services:"
    echo "───────────────────────────────────────"
    
    if systemctl is-active strongswan-starter &>/dev/null; then
        print_success "strongswan-starter: running"
    else
        print_error "strongswan-starter: stopped"
    fi
    
    if systemctl is-active xl2tpd &>/dev/null; then
        print_success "xl2tpd: running"
    else
        print_error "xl2tpd: stopped"
    fi
    
    echo ""
    
    # Test connectivity if connected
    if ip link show ppp0 &>/dev/null; then
        echo "Connectivity Test:"
        echo "───────────────────────────────────────"
        
        local EXT_IP=$(curl -s --interface ppp0 --max-time 5 https://api.ipify.org 2>/dev/null)
        if [ -n "$EXT_IP" ]; then
            print_success "External IP: $EXT_IP"
        else
            print_error "Cannot reach internet through VPN"
        fi
    fi
}

#-------------------------------------------------------------------------------
# uninstall - Remove VPN configuration
#-------------------------------------------------------------------------------
cmd_uninstall() {
    print_header
    
    echo "This will remove all L2TP VPN configurations."
    read -p "Are you sure? (y/N): " confirm
    
    if [ "$confirm" != "y" ] && [ "$confirm" != "Y" ]; then
        echo "Cancelled."
        exit 0
    fi
    
    print_info "Stopping services..."
    cmd_close 2>/dev/null || true
    
    systemctl stop l2tp-vpn 2>/dev/null || true
    systemctl disable l2tp-vpn 2>/dev/null || true
    
    print_info "Removing configuration files..."
    rm -f /etc/ipsec.conf
    rm -f /etc/ipsec.secrets
    rm -f /etc/xl2tpd/xl2tpd.conf
    rm -f /etc/ppp/options.l2tpd.client
    rm -f /etc/systemd/system/l2tp-vpn.service
    rm -f /usr/local/bin/l2tp-watchdog.sh
    rm -f /etc/cron.d/l2tp-watchdog
    rm -rf /etc/l2tp-vpn
    
    systemctl daemon-reload
    
    print_info "Removing packages..."
    read -p "Remove xl2tpd, strongswan, ppp packages? (y/N): " remove_pkgs
    
    if [ "$remove_pkgs" = "y" ] || [ "$remove_pkgs" = "Y" ]; then
        apt remove -y xl2tpd strongswan ppp > /dev/null 2>&1 || true
        apt autoremove -y > /dev/null 2>&1 || true
        print_success "Packages removed"
    fi
    
    echo ""
    print_success "VPN uninstalled"
}

#-------------------------------------------------------------------------------
# Main
#-------------------------------------------------------------------------------
check_root

case "${1:-}" in
    install|setup|configure)
        cmd_install
        ;;
    open|connect|start|up)
        cmd_open
        ;;
    close|disconnect|stop|down)
        cmd_close
        ;;
    status|info)
        cmd_status
        ;;
    uninstall|remove)
        cmd_uninstall
        ;;
    *)
        echo "L2TP/IPsec VPN Manager"
        echo ""
        echo "Usage: $0 <command>"
        echo ""
        echo "Commands:"
        echo "  install     Install and configure VPN (prompts for credentials)"
        echo "  open        Connect to VPN"
        echo "  close       Disconnect from VPN"
        echo "  status      Show VPN status"
        echo "  uninstall   Remove VPN configuration"
        echo ""
        echo "Examples:"
        echo "  $0 install      # Setup VPN (interactive)"
        echo "  $0 open         # Connect"
        echo "  $0 status       # Check connection"
        echo "  $0 close        # Disconnect"
        exit 1
        ;;
esac
