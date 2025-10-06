#!/bin/bash

WEBHOOK_URL=""
DRY_RUN=false
LOG_FILE="/var/log/docker-health-monitor.log"

while [[ $# -gt 0 ]]; do
    case $1 in
        --notify-webhook)
            WEBHOOK_URL="$2"
            shift 2
            ;;
        --dry-run)
            DRY_RUN=true
            shift
            ;;
        *)
            echo "Unknown option: $1"
            exit 1
            ;;
    esac
done

if ! command -v docker &> /dev/null; then
    echo "Error: Docker is not installed"
    exit 1
fi

log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $1" | tee -a "$LOG_FILE"
}

notify() {
    local message="$1"
    if [ -n "$WEBHOOK_URL" ]; then
        curl -X POST "$WEBHOOK_URL" \
            -H 'Content-Type: application/json' \
            -d "{\"text\": \"🐳 $message\"}" \
            --silent --output /dev/null
    fi
}

log "=== Starting Docker health check ==="

CONTAINERS=$(docker ps --format "{{.ID}}:{{.Names}}:{{.Status}}")

if [ -z "$CONTAINERS" ]; then
    log "No running containers found"
    exit 0
fi

UNHEALTHY_COUNT=0
RESTARTED_COUNT=0

while IFS= read -r container; do
    CONTAINER_ID=$(echo "$container" | cut -d':' -f1)
    CONTAINER_NAME=$(echo "$container" | cut -d':' -f2)
    CONTAINER_STATUS=$(echo "$container" | cut -d':' -f3)

    HEALTH_STATUS=$(docker inspect --format='{{if .State.Health}}{{.State.Health.Status}}{{else}}no-healthcheck{{end}}' "$CONTAINER_ID")
    
    if [ "$HEALTH_STATUS" = "unhealthy" ]; then
        log "⚠️  Container $CONTAINER_NAME ($CONTAINER_ID) is unhealthy"
        UNHEALTHY_COUNT=$((UNHEALTHY_COUNT + 1))
        
        HEALTH_LOG=$(docker inspect --format='{{if .State.Health}}{{range .State.Health.Log}}{{.Output}}{{end}}{{end}}' "$CONTAINER_ID" | tail -n 5)
        log "Health check output: $HEALTH_LOG"
        
        if [ "$DRY_RUN" = false ]; then
            log "Attempting to restart container: $CONTAINER_NAME"
            
            if docker restart "$CONTAINER_ID" &> /dev/null; then
                log "✓ Successfully restarted $CONTAINER_NAME"
                notify "Container $CONTAINER_NAME was unhealthy and has been restarted"
                RESTARTED_COUNT=$((RESTARTED_COUNT + 1))
                
                sleep 10
                NEW_STATUS=$(docker inspect --format='{{if .State.Health}}{{.State.Health.Status}}{{else}}no-healthcheck{{end}}' "$CONTAINER_ID")
                log "New health status: $NEW_STATUS"
            else
                log "✗ Failed to restart $CONTAINER_NAME"
                notify "CRITICAL: Failed to restart unhealthy container $CONTAINER_NAME"
            fi
        else
            log "[DRY RUN] Would restart container: $CONTAINER_NAME"
        fi
        
    elif [ "$HEALTH_STATUS" = "healthy" ]; then
        log "✓ Container $CONTAINER_NAME is healthy"
    else
        log "ℹ️  Container $CONTAINER_NAME has no health check configured"
    fi
    
done <<< "$CONTAINERS"

EXITED_CONTAINERS=$(docker ps -a --filter "status=exited" --filter "restart=always" --format "{{.ID}}:{{.Names}}")

if [ -n "$EXITED_CONTAINERS" ]; then
    while IFS= read -r container; do
        CONTAINER_ID=$(echo "$container" | cut -d':' -f1)
        CONTAINER_NAME=$(echo "$container" | cut -d':' -f2)
        
        log "⚠️  Container $CONTAINER_NAME has exited unexpectedly"
        
        if [ "$DRY_RUN" = false ]; then
            log "Attempting to restart: $CONTAINER_NAME"
            docker start "$CONTAINER_ID" &> /dev/null
            notify "Container $CONTAINER_NAME was stopped and has been restarted"
        else
            log "[DRY RUN] Would start container: $CONTAINER_NAME"
        fi
    done <<< "$EXITED_CONTAINERS"
fi

log "=== Health check summary ==="
log "Unhealthy containers found: $UNHEALTHY_COUNT"
log "Containers restarted: $RESTARTED_COUNT"
log "==========================="