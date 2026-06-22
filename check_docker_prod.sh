#!/bin/bash

SERVERS=(
  ...
)
#Параметры
SSH_USER=""
error_exit() {
    echo "ОШИБКА: $1" >&2
    exit 1
}
info() {
    echo "[INFO] $1"
}

warning() {
    echo "[WARN] $1" >&2
}

while [[ $# -gt 0 ]]; do
        case "$1" in
                --user)
                  SSH_USER=$2
                  shift 2
                  ;;
                *)
                error_exit "Heизвестный параметр: $1"
                ;;
        esac
done

# Файл для сохранения результата
OUTPUT_FILE="$HOME/containers_report.txt"
> "$OUTPUT_FILE"

info "Отчёт создан: $(date '+%Y.%m.%d %H:%M')" >> "$OUTPUT_FILE"
for SERVER in "${SERVERS[@]}"; do
    echo "========================================" >> "$OUTPUT_FILE"
    info "Сервер: $SERVER" >> "$OUTPUT_FILE"

    # Выполняем команду через SSH
    RESULT=$(ssh -o ConnectTimeout=5 "$SSH_USER@$SERVER"  "sudo docker ps -a --format 'ID: {{.ID}}, STATUS: {{.Status}}, NAME: {{.Names}}'"  ) #sudo 2>&1
    SSH_EXIT_CODE=$?

    if [ $SSH_EXIT_CODE -ne 0 ]; then
        warning "ОШИБКА: Не удалось подключиться или выполнить команду." >> "$OUTPUT_FILE"
        sudo echo "$RESULT" >> "$OUTPUT_FILE"
    fi
    echo "$RESULT" >> "$OUTPUT_FILE"

    #info "Сервер: $SERVER"
done

info "Готово! Результат сохранён в $OUTPUT_FILE"