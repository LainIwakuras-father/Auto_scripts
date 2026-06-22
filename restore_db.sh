#!/usr/bin/env bash
set -euo pipefail

# ------------------------------
# Параметры по умолчанию
# ------------------------------
DUMP_FILE=""
FORMAT="Fc"                  # plain или custom
CONTAINER_NAME="postgres"
DB_NAME="framework"
DB_SUPERUSER="postgres"
DB_OWNER="framework"
DO_SCRIPT="/opt/promuc/do.sh"
SKIP_FRAMEWORK_STOP=false
SKIP_GITEA=false
AUTO_YES=false

# ------------------------------
# Функции вывода и ошибок
# ------------------------------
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

# ------------------------------
# Парсинг аргументов
# ------------------------------
while [[ $# -gt 0 ]]; do
    case "$1" in
        --dump)
            DUMP_FILE="$2"
            shift 2
            ;;
        --format)
            FORMAT="$2"
            if [[ "$FORMAT" != "Fc" && "$FORMAT" != "nonFc" ]]; then
                error_exit "Формат должен быть 'plain' или 'custom'"
            fi
            shift 2
            ;;
        --container)
            CONTAINER_NAME="$2"
            shift 2
            ;;
        --db-name)
            DB_NAME="$2"
            shift 2
            ;;
        --superuser)
            DB_SUPERUSER="$2"
            shift 2
            ;;
        --owner)
            DB_OWNER="$2"
            shift 2
            ;;
        --do-script)
            DO_SCRIPT="$2"
            shift 2
            ;;
        --skip-framework-stop)
            SKIP_FRAMEWORK_STOP=true
            shift
            ;;
        --skip-gitea)
            SKIP_GITEA=true
            shift
            ;;
        --yes)
            AUTO_YES=true
            shift
            ;;
        --help)
            cat <<EOF
Использование: $0 --dump <файл> [опции]

Обязательный параметр:
  --dump <файл>       путь к файлу дампа

Опции:
  --format Fc|nonFc   формат c параметром c или без Fc дампа (по умолчанию Fc)
  --container <имя>       имя Docker-контейнера PostgreSQL (по умолчанию postgres)
  --db-name <имя>         имя базы данных (по умолчанию framework)
  --superuser <user>      суперпользователь PostgreSQL (по умолчанию postgres)
  --owner <user>          владелец после восстановления (по умолчанию framework)
  --do-script <путь>      путь к скрипту do.sh (по умолчанию ./do.sh)
  --skip-framework-stop   не останавливать и не запускать framework
  --skip-gitea            не перезапускать gitea
  --yes                   пропустить подтверждение удаления базы
  --help                  показать эту справку
EOF
            exit 0
            ;;
        *)
            error_exit "Неизвестный параметр: $1"
            ;;
    esac
done

# ------------------------------
# Проверка обязательных параметров и зависимостей
# ------------------------------
if [[ -z "$DUMP_FILE" ]]; then
    error_exit "Не указан файл дампа (--dump)"
fi
if [[ ! -f "$DUMP_FILE" ]]; then
    error_exit "Файл дампа не найден: $DUMP_FILE"
fi
if ! command -v docker &> /dev/null; then
    error_exit "Docker не установлен или не в PATH"
fi
if ! sudo docker ps --format '{{.Names}}' | grep -qx "$CONTAINER_NAME"; then
    error_exit "Контейнер '$CONTAINER_NAME' не запущен"
fi

# Проверяем do.sh, только если не отключена остановка сервисов
if [[ "$SKIP_FRAMEWORK_STOP" == false ]] && [[ ! -x "$DO_SCRIPT" ]]; then
    error_exit "Скрипт $DO_SCRIPT не найден или не исполняем. Укажите верный путь через --do-script или используйте --skip-framework-stop"
fi
# ------------------------------
# Функция выполнения команды в контейнере
# ------------------------------
docker_exec() {
    # $1 = команда (строка), остальное - аргументы
   sudo docker exec -i "$CONTAINER_NAME" "$@"
}

docker_psql() {
    sudo docker exec "$CONTAINER_NAME" psql -U "$DB_SUPERUSER" "$@"
}

# ------------------------------
# 1. Остановка сервиса Framework (если требуется)
# ------------------------------
info "Остановка сервиса framework..."
(cd "$(dirname "$DO_SCRIPT")" && sudo ./"$(basename "$DO_SCRIPT")" framework down) || error_exit "Не удалось остановить framework"


# ------------------------------
# 2. Принудительное удаление и создание базы
# ------------------------------
info "Подготовка базы данных '$DB_NAME'..."

# Удаляем базу, если существует
sudo docker exec "$CONTAINER_NAME" dropdb -U "$DB_SUPERUSER" "$DB_NAME"
# Создаём новую базу с нужным владельцем
sudo docker exec "$CONTAINER_NAME" createdb -U "$DB_SUPERUSER" -O "$DB_OWNER" "$DB_NAME"

# ------------------------------
# 3. Подготовка TimescaleDB (pre_restore)
# ------------------------------
info "Вызов timescaledb_pre_restore()..."
docker_psql -d "$DB_NAME" -c "SELECT timescaledb_pre_restore();" || warning "timescaledb_pre_restore() не выполнилась (возможно TimescaleDB не установлена)"

# ------------------------------
# 4. Восстановление дампа
# ------------------------------
info "Восстановление дампа из файла: $DUMP_FILE ($FORMAT параметр)"
#если дамп базы данных был выгружен с параметром -Fc:
if [[ "$FORMAT" == "Fc" ]]; then
    docker_exec pg_restore -U "$DB_SUPERUSER" -d "$DB_NAME" -Fc -v --no-owner --no-privileges < "$DUMP_FILE" || error_exit "Ошибка при восстановлении custom-дампа"
else
    docker_exec psql -U "$DB_SUPERUSER" "$DB_NAME" < "$DUMP_FILE"
fi
info "Восстановление завершено"

# ------------------------------
# 5. Смена владельца таблиц и последовательностей
# ------------------------------
info "Смена владельца на '$DB_OWNER' для таблиц и последовательностей в схеме public..."

# Таблицы
#Меняем владельца таблиц и последовательностей в схеме public
for tbl in `sudo docker exec -i postgres psql -U postgres -d framework -qAt -c "select tablename from pg_tables where schemaname = 'public';"` ; do sudo docker exec -i postgres psql -U postgres -d framework -c "alter table \"$tbl\" owner to framework"; done
for tbl in `sudo docker exec -i postgres psql -U postgres -d framework -qAt -c "select sequence_name from information_schema.sequences where sequence_schema = 'public';"` ; do sudo docker exec -i postgres psql -U postgres -d framework -c "alter sequence \"$tbl\" owner to framework"; done

# Последовательности
info "Владельцы изменены"

# ------------------------------
# 6. Завершение восстановления TimescaleDB
# ------------------------------
info "Вызов timescaledb_post_restore()..."
docker_psql -d "$DB_NAME" -c "SELECT timescaledb_post_restore();" || warning "timescaledb_post_restore() не выполнилась"

# ------------------------------
# 7. Запуск сервисов
# ------------------------------
if [[ "$SKIP_FRAMEWORK_STOP" == false ]]; then
    info "Запуск сервиса framework..."
    (cd "$(dirname "$DO_SCRIPT")" && sudo ./"$(basename "$DO_SCRIPT")" framework up -d) || error_exit "Не удалось запустить framework"
fi

if [[ "$SKIP_GITEA" == false ]] && [[ "$SKIP_FRAMEWORK_STOP" == false ]]; then
    info "Перезапуск сервиса gitea с принудительным пересозданием контейнера..."
    (cd "$(dirname "$DO_SCRIPT")" && sudo ./"$(basename "$DO_SCRIPT")" gitea up -d --force-recreate) || warning "Не удалось перезапустить gitea"
fi

info "Восстановление БД успешно завершено!"
