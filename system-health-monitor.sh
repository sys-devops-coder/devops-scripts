#!/bin/bash

CPU_THRESHOLD=80
MEMORY_THRESHOLD=85
DISK_THRESHOLD=90
EMAIL=""
WEBHOOK=""

while [[ $# -gt 0 ]]; do
    case $1 in
        --email)
            EMAIL="$2"
            shift 2
            ;;
        --webhook)
            WEBHOOK="$2"
            shift 2
            ;;
        *)
            echo "Unknown option: $1"
            exit 1
            ;;
    esac
done

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' 

send_alert() {
    local message="$1"
    local severity="$2"
    
    echo -e "${RED}[ALERT]${NC} $message"
    
    if [ -n "$WEBHOOK" ]; then
        curl -X POST "$WEBHOOK" \
            -H 'Content-Type: application/json' \
            -d "{\"text\": \"🚨 [$severity] $message\"}" \
            --silent --output /dev/null
    fi
    
    if [ -n "$EMAIL" ]; then
        echo "$message" | mail -s "System Alert: $severity" "$EMAIL"
    fi
}

echo "=== System Health Check - $(date) ==="
echo ""

echo "Checking CPU usage..."
CPU_USAGE=$(top -bn1 | grep "Cpu(s)" | sed "s/.*, *\([0-9.]*\)%* id.*/\1/" | awk '{print 100 - $1}')
CPU_USAGE_INT=${CPU_USAGE%.*}

if [ "$CPU_USAGE_INT" -gt "$CPU_THRESHOLD" ]; then
    echo -e "${RED}✗${NC} CPU: ${CPU_USAGE}% (Threshold: ${CPU_THRESHOLD}%)"
    send_alert "High CPU usage: ${CPU_USAGE}%" "CRITICAL"
else
    echo -e "${GREEN}✓${NC} CPU: ${CPU_USAGE}%"
fi

echo "Checking memory usage..."
MEMORY_USAGE=$(free | grep Mem | awk '{print ($3/$2) * 100.0}')
MEMORY_USAGE_INT=${MEMORY_USAGE%.*}

if [ "$MEMORY_USAGE_INT" -gt "$MEMORY_THRESHOLD" ]; then
    echo -e "${RED}✗${NC} Memory: ${MEMORY_USAGE}% (Threshold: ${MEMORY_THRESHOLD}%)"
    send_alert "High memory usage: ${MEMORY_USAGE}%" "CRITICAL"
else
    echo -e "${GREEN}✓${NC} Memory: ${MEMORY_USAGE}%"
fi

echo "Checking disk usage..."
DISK_USAGE=$(df -h / | awk 'NR==2 {print $5}' | sed 's/%//')

if [ "$DISK_USAGE" -gt "$DISK_THRESHOLD" ]; then
    echo -e "${RED}✗${NC} Disk: ${DISK_USAGE}% (Threshold: ${DISK_THRESHOLD}%)"
    send_alert "High disk usage: ${DISK_USAGE}%" "WARNING"
else
    echo -e "${GREEN}✓${NC} Disk: ${DISK_USAGE}%"
fi

echo "Checking critical services..."
SERVICES=("sshd" "cron")

for service in "${SERVICES[@]}"; do
    if systemctl is-active --quiet "$service"; then
        echo -e "${GREEN}✓${NC} Service $service: running"
    else
        echo -e "${RED}✗${NC} Service $service: stopped"
        send_alert "Service $service is not running" "CRITICAL"
    fi
done

echo "Checking system load..."
LOAD_AVG=$(uptime | awk -F'load average:' '{print $2}' | awk '{print $1}' | sed 's/,//')
echo -e "${GREEN}✓${NC} Load average: $LOAD_AVG"

if command -v apt &> /dev/null; then
    echo "Checking for updates..."
    UPDATES=$(apt list --upgradable 2>/dev/null | grep -c upgradable)
    if [ "$UPDATES" -gt 0 ]; then
        echo -e "${YELLOW}⚠${NC} Available updates: $UPDATES"
    else
        echo -e "${GREEN}✓${NC} System is up to date"
    fi
fi

echo ""
echo "=== Health check completed ==="