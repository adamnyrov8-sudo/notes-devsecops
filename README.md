# Notes DevSecOps — Микросервисная система управления заметками

Учебный проект по дисциплине **«Введение в DevSecOps»**. Система состоит из трёх изолированных микросервисов на .NET 8, взаимодействующих между собой по HTTP, и реляционной базы данных PostgreSQL 16.

## Архитектура системы (C4)

Схема архитектуры (уровни Context, Container, Component) и скриншоты проверки находятся в папке `docs/`:
- Редактируемый файл: `docs/architecture.drawio`
- Изображения схемы: `docs/architecture.png`

### Список сервисов
1. **Notes Service (`notes-service`, порт `8081`)** — основной сервис управления заметками. Принимает запросы на создание и получение заметок, сохраняет их в PostgreSQL, отправляет текст на анализ тегов в `tags-service` и фиксирует событие в `audit-service`.
2. **Tags Service (`tags-service`, порт `8082`)** — микросервис анализа текста заметки и автоматического формирования тегов.
3. **Audit Service (`audit-service`, порт `8083`)** — микросервис аудита и журналирования действий пользователей в системе.
4. **PostgreSQL (`db`, образ `postgres:16`, порт `5432`)** — единая база данных системы (`app`) с постоянным хранилищем в Docker volume (`db_data`).

## Используемые технологии
- **Backend:** C# / .NET 8 (ASP.NET Core Minimal API)
- **База данных:** PostgreSQL 16 (`Npgsql`)
- **Контейнеризация и оркестрация:** Docker, Docker Compose
- **Конфигурация:** переменные окружения (`environment` в `docker-compose.yml`)

## Инструкция по запуску

1. Клонируйте репозиторий и перейдите в папку проекта:
   ```bash
   git clone https://github.com
   cd notes-devsecops
   ```

2. Соберите образы и запустите все контейнеры в фоновом режиме:
   ```bash
   docker compose up -d --build
   ```

3. Проверьте статус запущенных сервисов и базы данных:
   ```bash
   docker compose ps
   ```

4. Просмотр логов работы сервисов:
   ```bash
   docker compose logs
   ```

## Проверка работы и сценарий использования (curl)

1. **Создание заметки** (запускает цепочку `Notes Service` -> `Tags Service` -> `Audit Service` -> `PostgreSQL`):
   ```bash
   curl -i -X POST http://localhost:8081/api/notes \
     -H "Content-Type: application/json" \
     -d '{"title":"DevSecOps","content":"Docker security test"}'
   ```

2. **Получение списка заметок из БД**:
   ```bash
   curl http://localhost:8081/api/notes
   ```

3. **Проверка тегов и журнала аудита**:
   ```bash
   curl http://localhost:8082/api/tags
   curl http://localhost:8083/api/audit
   ```

4. **Проверка сохранения данных после перезапуска контейнеров**:
   ```bash
   docker compose restart
   curl http://localhost:8081/api/notes
   ```
