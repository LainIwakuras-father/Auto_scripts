#!/bin/bash
# Список серверов (IP или hostname)
SERVERS=(
    #"10.98.17.247"
    "myserver3"
    # ... добавьте все 12 серверов
)

SSH_USER="urob"

# Файл для сохранения результата
OUTPUT_FILE="containers_report.txt"
> "$OUTPUT_FILE"

for SERVER in "${SERVERS[@]}"; do
    echo "========================================" >> "$OUTPUT_FILE"
    echo "Сервер: $SERVER" >> "$OUTPUT_FILE"

    # Выполняем команду через SSH
    RESULT=$(ssh -o ConnectTimeout=5 "$SERVER"  "docker ps -a --format 'ID: {{.ID}}, STATUS: {{.Status}}, NAME: {{.Names}}'"  ) #sudo 2>&1
    SSH_EXIT_CODE=$?

    if [ $SSH_EXIT_CODE -ne 0 ]; then
        echo "❌ ОШИБКА: Не удалось подключиться или выполнить команду." >> "$OUTPUT_FILE"
        echo "$RESULT" >> "$OUTPUT_FILE"
    fi
    echo "$RESULT" >> "$OUTPUT_FILE"
done

echo "Готово! Результат сохранён в $OUTPUT_FILE"