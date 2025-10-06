#!/bin/bash

BACKUP_SOURCE=""
S3_BUCKET=""
RETENTION_DAYS=30
TIMESTAMP=$(date +%Y%m%d_%H%M%S)
TEMP_DIR="/tmp/backups"
LOG_FILE="/var/log/backup-s3.log"

# Parse arguments
while [[ $# -gt 0 ]]; do
    case $1 in
        --source)
            BACKUP_SOURCE="$2"
            shift 2
            ;;
        --bucket)
            S3_BUCKET="$2"
            shift 2
            ;;
        --retention-days)
            RETENTION_DAYS="$2"
            shift 2
            ;;
        *)
            echo "Unknown option: $1"
            echo "Usage: $0 --source /path --bucket my-bucket [--retention-days 30]"
            exit 1
            ;;
    esac
done

if [ -z "$BACKUP_SOURCE" ] || [ -z "$S3_BUCKET" ]; then
    echo "Error: --source and --bucket are required"
    exit 1
fi

if [ ! -d "$BACKUP_SOURCE" ]; then
    echo "Error: Source directory does not exist: $BACKUP_SOURCE"
    exit 1
fi

log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $1" | tee -a "$LOG_FILE"
}

log "Starting backup process..."

mkdir -p "$TEMP_DIR"

DIR_NAME=$(basename "$BACKUP_SOURCE")
BACKUP_FILE="${DIR_NAME}_${TIMESTAMP}.tar.gz"
BACKUP_PATH="${TEMP_DIR}/${BACKUP_FILE}"

log "Creating compressed archive: $BACKUP_FILE"
if tar -czf "$BACKUP_PATH" -C "$(dirname "$BACKUP_SOURCE")" "$DIR_NAME" 2>/dev/null; then
    BACKUP_SIZE=$(du -h "$BACKUP_PATH" | cut -f1)
    log "Backup created successfully (Size: $BACKUP_SIZE)"
else
    log "ERROR: Failed to create backup archive"
    exit 1
fi

log "Calculating checksum..."
MD5_SUM=$(md5sum "$BACKUP_PATH" | awk '{print $1}')
log "MD5: $MD5_SUM"

log "Uploading to S3: s3://${S3_BUCKET}/${BACKUP_FILE}"
if aws s3 cp "$BACKUP_PATH" "s3://${S3_BUCKET}/${BACKUP_FILE}" \
    --metadata "md5=$MD5_SUM,source=$BACKUP_SOURCE" \
    --storage-class STANDARD_IA; then
    log "Upload successful"
else
    log "ERROR: Failed to upload to S3"
    rm -f "$BACKUP_PATH"
    exit 1
fi

log "Cleaning up local backup file..."
rm -f "$BACKUP_PATH"

log "Checking for old backups to remove (retention: ${RETENTION_DAYS} days)..."
CUTOFF_DATE=$(date -d "${RETENTION_DAYS} days ago" +%Y-%m-%d)

aws s3 ls "s3://${S3_BUCKET}/${DIR_NAME}_" | while read -r line; do
    FILE_DATE=$(echo "$line" | awk '{print $1}')
    FILE_NAME=$(echo "$line" | awk '{print $4}')
    
    if [[ "$FILE_DATE" < "$CUTOFF_DATE" ]]; then
        log "Removing old backup: $FILE_NAME (Date: $FILE_DATE)"
        aws s3 rm "s3://${S3_BUCKET}/${FILE_NAME}"
    fi
done

log "Backup process completed successfully"
log "Backup location: s3://${S3_BUCKET}/${BACKUP_FILE}"
log "----------------------------------------"