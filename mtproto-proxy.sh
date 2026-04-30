#!/bin/bash

#=====================
# MTPROTO PROXY SETUP
#=====================

readonly RED='\033[0;31m'
readonly GREEN='\033[0;32m'
readonly CYAN='\033[0;36m'
readonly WHITE='\033[1;37m'
readonly GRAY='\033[0;90m'
readonly PURPLE='\033[0;35m'
readonly NC='\033[0m'

readonly CHECK="✓"
readonly CROSS="✗"
readonly INFO="*"
readonly ARROW="→"

#===================
# UTILITY FUNCTIONS
#===================

error() {
    echo -e "${RED}${CROSS}${NC} $1"
    exit 1
}

section() {
    local title="$1"
    local line
    line=$(printf '=%.0s' $(seq 1 ${#title}))
    echo
    echo -e "${GREEN}${title}${NC}"
    echo -e "${GREEN}${line}${NC}"
    echo
}

#============
# USER INPUT
#============

input_domain() {
    echo -ne "${CYAN}Enter your domain (e.g. example.com): ${NC}"
    read DOMAIN
    while [[ -z "$DOMAIN" ]]; do
        echo -e "${RED}${CROSS}${NC} Domain cannot be empty"
        echo
        echo -ne "${CYAN}Enter your domain: ${NC}"
        read DOMAIN
    done
}

detect_ip() {
    SERVER_IP=$(curl -4 -s --max-time 5 ifconfig.me)
    if [[ -z "$SERVER_IP" ]]; then
        error "Failed to detect server IP"
    fi
    echo -e "${CYAN}Server IP: ${WHITE}${SERVER_IP}${NC}"
}

generate_credentials() {
    PROXY_DOMAIN="proxy.${DOMAIN}"
    SECRET=$(head -c 16 /dev/urandom | xxd -ps)
    TOKEN="ee${SECRET}$(echo -n "${PROXY_DOMAIN}" | xxd -ps)"
}

#==============
# SYSTEM SETUP
#==============

setup_system() {
    section "System Setup"
    echo -e "${CYAN}${INFO}${NC} Installing packages..."
    echo -e "${GRAY}  ${ARROW}${NC} Installing base dependencies"
    if ! apt-get install -y debian-keyring debian-archive-keyring apt-transport-https curl > /dev/null 2>&1; then
        error "Failed to install base dependencies"
    fi
    echo -e "${GRAY}  ${ARROW}${NC} Adding Caddy repository"
    curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/gpg.key' | gpg --dearmor -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg 2>/dev/null
    curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt' | tee /etc/apt/sources.list.d/caddy-stable.list > /dev/null
    echo -e "${GRAY}  ${ARROW}${NC} Updating package lists"
    if ! apt-get update -y > /dev/null 2>&1; then
        error "Failed to update package lists"
    fi
    echo -e "${GRAY}  ${ARROW}${NC} Upgrading packages"
    if ! apt-get upgrade -y > /dev/null 2>&1; then
        error "Failed to upgrade packages"
    fi
    echo -e "${GRAY}  ${ARROW}${NC} Installing build tools and services"
    if ! apt-get install -y git build-essential libssl-dev zlib1g-dev haproxy caddy docker.io > /dev/null 2>&1; then
        error "Failed to install packages"
    fi
    echo -e "${GREEN}${CHECK}${NC} Packages installed successfully!"
}

#===============
# MTPROXY BUILD
#===============

build_mtproxy() {
    section "MTProxy Build"
    echo -e "${CYAN}${INFO}${NC} Building MTProxy from source..."
    echo -e "${GRAY}  ${ARROW}${NC} Cloning repository"
    cd ~
    if ! git clone https://github.com/supermegaelf/mtproxy.git > /dev/null 2>&1; then
        error "Failed to clone MTProxy repository"
    fi
    echo -e "${GRAY}  ${ARROW}${NC} Compiling"
    cd mtproxy
    if ! make > /dev/null 2>&1; then
        error "Failed to compile MTProxy"
    fi
    echo -e "${GRAY}  ${ARROW}${NC} Installing binary"
    mkdir -p /opt/MTProxy
    cp objs/bin/mtproto-proxy /opt/MTProxy/
    cd ~ && rm -rf mtproxy/
    echo -e "${GREEN}${CHECK}${NC} MTProxy built and installed successfully!"
}

#===============
# NETWORK SETUP
#===============

configure_sysctl() {
    section "Network Setup"
    echo -e "${CYAN}${INFO}${NC} Applying network tuning..."
    echo -e "${GRAY}  ${ARROW}${NC} Writing sysctl configuration"
    cat <<'EOF' > /etc/sysctl.d/99-mtproto.conf
net.core.somaxconn = 65535
net.ipv4.tcp_max_syn_backlog = 8192
net.ipv4.ip_local_port_range = 10240 65535
net.ipv4.tcp_fin_timeout = 15
net.ipv4.tcp_tw_reuse = 1
net.core.rmem_max = 67108864
net.core.wmem_max = 67108864
net.ipv4.tcp_rmem = 4096 87380 67108864
net.ipv4.tcp_wmem = 4096 65536 67108864
net.ipv4.tcp_mtu_probing = 1
net.ipv4.tcp_fastopen = 3
net.ipv4.tcp_syncookies = 1
fs.file-max = 1000000
net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = bbr
EOF
    echo -e "${GRAY}  ${ARROW}${NC} Applying settings"
    sysctl --system > /dev/null 2>&1
    ulimit -n 1048576
    echo -e "${GREEN}${CHECK}${NC} Network tuning applied!"
}

#==========================
# TELEGRAM CONFIG DOWNLOAD
#==========================

download_telegram_configs() {
    section "Telegram Configuration"
    echo -e "${CYAN}${INFO}${NC} Downloading Telegram configuration files..."
    echo -e "${GRAY}  ${ARROW}${NC} Downloading proxy-secret"
    if ! curl -s https://core.telegram.org/getProxySecret -o /opt/MTProxy/proxy-secret; then
        error "Failed to download proxy-secret"
    fi
    echo -e "${GRAY}  ${ARROW}${NC} Downloading proxy-multi.conf"
    if ! curl -s https://core.telegram.org/getProxyConfig -o /opt/MTProxy/proxy-multi.conf; then
        error "Failed to download proxy-multi.conf"
    fi
    echo -e "${GREEN}${CHECK}${NC} Telegram configuration downloaded!"
}

#=================
# MTPROXY SERVICE
#=================

setup_mtproxy_service() {
    section "MTProxy Service"
    echo -e "${CYAN}${INFO}${NC} Configuring MTProxy service..."
    echo -e "${GRAY}  ${ARROW}${NC} Creating systemd service"
    cat > /etc/systemd/system/mtprotoproxy.service << EOF
[Unit]
Description=MTProxy
After=network.target

[Service]
Type=simple
WorkingDirectory=/opt/MTProxy
ExecStart=/opt/MTProxy/mtproto-proxy -u nobody -p 8888 -H 8844 -S ${SECRET} -D ${PROXY_DOMAIN} --aes-pwd proxy-secret proxy-multi.conf --multithread --epoll-timeout -1
Restart=on-failure

[Install]
WantedBy=multi-user.target
EOF
    echo -e "${GRAY}  ${ARROW}${NC} Enabling and starting service"
    systemctl daemon-reload > /dev/null 2>&1
    systemctl enable mtprotoproxy > /dev/null 2>&1
    if ! systemctl restart mtprotoproxy > /dev/null 2>&1; then
        error "Failed to start MTProxy service"
    fi
    echo -e "${GREEN}${CHECK}${NC} MTProxy service started!"
}

#===============
# HAPROXY SETUP
#===============

configure_haproxy() {
    section "HAProxy Setup"
    echo -e "${CYAN}${INFO}${NC} Configuring HAProxy..."
    echo -e "${GRAY}  ${ARROW}${NC} Writing routing configuration"
    cat >> /etc/haproxy/haproxy.cfg << EOF

frontend main_front
        mode tcp
        maxconn 27495
        bind *:443 alpn h2,http/1.1
        log global
        option tcplog
        option dontlog-normal
        tcp-request inspect-delay 5s
        tcp-request content accept if { req_ssl_hello_type 1 }

        use_backend default_backend if { src 127.0.0.1 } { req.ssl_sni -i ${PROXY_DOMAIN} }
        use_backend tg_backend if { req.ssl_sni -i ${PROXY_DOMAIN} }
        default_backend default_backend

backend tg_backend
        mode tcp
        server tg_server 127.0.0.1:8844 check

backend default_backend
        mode tcp
        server def_server 127.0.0.1:4443 check
EOF
    echo -e "${GRAY}  ${ARROW}${NC} Validating configuration"
    if ! haproxy -c -f /etc/haproxy/haproxy.cfg > /dev/null 2>&1; then
        error "HAProxy configuration is invalid"
    fi
    echo -e "${GRAY}  ${ARROW}${NC} Enabling and restarting service"
    systemctl enable haproxy > /dev/null 2>&1
    if ! systemctl restart haproxy > /dev/null 2>&1; then
        error "Failed to restart HAProxy"
    fi
    echo -e "${GREEN}${CHECK}${NC} HAProxy configured and started!"
}

#====================
# MASKING SITE SETUP
#====================

setup_masking_site() {
    section "Masking Site Setup"
    echo -e "${CYAN}${INFO}${NC} Setting up masking site..."
    echo -e "${GRAY}  ${ARROW}${NC} Updating /etc/hosts"
    echo "127.0.0.1 ${PROXY_DOMAIN}" >> /etc/hosts
    echo -e "${GRAY}  ${ARROW}${NC} Starting OwnCloud container"
    systemctl start docker > /dev/null 2>&1
    if ! docker run -d -p 8000:80 --restart always -v /var/owncloud:/var/www/html owncloud:10 > /dev/null 2>&1; then
        error "Failed to start OwnCloud container"
    fi
    echo -e "${GRAY}  ${ARROW}${NC} Writing Caddy configuration"
    cat > /etc/caddy/Caddyfile << EOF
{
    https_port 4443
}

${DOMAIN} {
    redir / tg://proxy?server=${SERVER_IP}&port=443&secret=${TOKEN} 302
    reverse_proxy 127.0.0.1:8000
}
EOF
    echo -e "${GRAY}  ${ARROW}${NC} Enabling and starting Caddy"
    systemctl enable caddy > /dev/null 2>&1
    if ! systemctl restart caddy > /dev/null 2>&1; then
        error "Failed to start Caddy"
    fi
    echo -e "${GREEN}${CHECK}${NC} Masking site configured!"
}

#================
# FIREWALL SETUP
#================

setup_firewall() {
    section "Firewall Setup"
    echo -e "${CYAN}${INFO}${NC} Configuring firewall..."
    echo -e "${GRAY}  ${ARROW}${NC} Allowing SSH"
    ufw allow 22/tcp > /dev/null 2>&1
    echo -e "${GRAY}  ${ARROW}${NC} Allowing HTTP and HTTPS"
    ufw allow 80/tcp > /dev/null 2>&1
    ufw allow 443/tcp > /dev/null 2>&1
    echo -e "${GRAY}  ${ARROW}${NC} Enabling firewall"
    echo "y" | ufw enable > /dev/null 2>&1
    echo -e "${GREEN}${CHECK}${NC} Firewall configured!"
}

#============
# CRON SETUP
#============

setup_cron() {
    section "Auto-update Setup"
    echo -e "${CYAN}${INFO}${NC} Configuring auto-update..."
    echo -e "${GRAY}  ${ARROW}${NC} Writing update script"
    cat <<'EOF' > /opt/MTProxy/update.sh
#!/bin/bash
cd "$(dirname "$0")"
curl -s https://core.telegram.org/getProxySecret -o proxy-secret &&
curl -s https://core.telegram.org/getProxyConfig -o proxy-multi.conf &&
systemctl restart mtprotoproxy.service
EOF
    chmod +x /opt/MTProxy/update.sh
    echo -e "${GRAY}  ${ARROW}${NC} Adding cron job"
    (crontab -l 2>/dev/null; echo "0 4 * * * /bin/bash /opt/MTProxy/update.sh > /dev/null 2>&1") | crontab -
    echo -e "${GREEN}${CHECK}${NC} Auto-update configured!"
}

#======
# MAIN
#======

echo
echo -e "${PURPLE}==============${NC}"
echo -e "${WHITE}MTPROTO SETUP${NC}"
echo -e "${PURPLE}==============${NC}"

section "Configuration Input"
input_domain
detect_ip
generate_credentials

setup_system
build_mtproxy
configure_sysctl
download_telegram_configs
setup_mtproxy_service
configure_haproxy
setup_masking_site
setup_firewall
setup_cron

output_file="/root/mtproxy.txt"
{
    echo "Domain:  https://${DOMAIN}"
    echo "MTProto: tg://proxy?server=${SERVER_IP}&port=443&secret=${TOKEN}"
} > "$output_file"

echo
echo -e "${PURPLE}========================${NC}"
echo -e "${GREEN}${CHECK}${NC} Installation complete"
echo -e "${PURPLE}========================${NC}"
echo
echo -e "${CYAN}MTProto Link:${NC}"
echo -e "${WHITE}tg://proxy?server=${SERVER_IP}&port=443&secret=${TOKEN}${NC}"
echo
echo -e "${CYAN}Short Link:${NC}"
echo -e "${WHITE}https://${DOMAIN}${NC}"
echo
echo -e "${CYAN}Useful Commands:${NC}"
echo -e "${WHITE}• View logs: journalctl -u mtprotoproxy -f${NC}"
echo -e "${WHITE}• View link: cat ${output_file}${NC}"
echo
