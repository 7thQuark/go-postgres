# Go + PostgreSQL with Docker Compose

[← Back to all guides: It Works On My Container](https://github.com/7thQuark/it-works-on-my-container)

Build a small task API: add, list and delete tasks, stored in PostgreSQL. It uses only Go's standard `net/http` (Go 1.22 routing) plus the `pgx` database driver. Docker runs both the app and the database, so you only need Docker installed.

**You'll end up with:**

```
go-postgres/
├── main.go              # the Go app
├── go.mod               # Go module + dependencies
├── go.sum               # dependency checksums
├── Dockerfile           # multi-stage build to a tiny image
├── docker-compose.yml   # runs the app + database together
├── .env                 # your passwords (never commit this)
└── .gitignore
```

## 1. Make the project folder

```bash
mkdir go-postgres && cd go-postgres
```

## 2. The app

Connects to the database, creates a `tasks` table on start-up, and serves four routes using Go 1.22 method + path patterns like `DELETE /tasks/{id}`.

Copy into **`main.go`**:

```go
package main

import (
	"context"
	"encoding/json"
	"fmt"
	"log"
	"net/http"
	"os"
	"strconv"

	"github.com/jackc/pgx/v5/pgxpool"
)

type Task struct {
	ID    int    `json:"id"`
	Title string `json:"title"`
}

var db *pgxpool.Pool

func writeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	json.NewEncoder(w).Encode(v)
}

func home(w http.ResponseWriter, r *http.Request) {
	fmt.Fprint(w, "Welcome to the Go Application.")
}

func getTasks(w http.ResponseWriter, r *http.Request) {
	rows, err := db.Query(r.Context(), "SELECT id, title FROM tasks ORDER BY id")
	if err != nil {
		http.Error(w, err.Error(), http.StatusInternalServerError)
		return
	}
	defer rows.Close()
	tasks := []Task{}
	for rows.Next() {
		var t Task
		if err := rows.Scan(&t.ID, &t.Title); err != nil {
			http.Error(w, err.Error(), http.StatusInternalServerError)
			return
		}
		tasks = append(tasks, t)
	}
	writeJSON(w, http.StatusOK, tasks)
}

func addTask(w http.ResponseWriter, r *http.Request) {
	var in struct {
		Title string `json:"title"`
	}
	if err := json.NewDecoder(r.Body).Decode(&in); err != nil || in.Title == "" {
		writeJSON(w, http.StatusBadRequest, map[string]string{"error": "title is required"})
		return
	}
	t := Task{Title: in.Title}
	err := db.QueryRow(r.Context(),
		"INSERT INTO tasks (title) VALUES ($1) RETURNING id", in.Title).Scan(&t.ID)
	if err != nil {
		http.Error(w, err.Error(), http.StatusInternalServerError)
		return
	}
	writeJSON(w, http.StatusCreated, t)
}

func deleteTask(w http.ResponseWriter, r *http.Request) {
	id, err := strconv.Atoi(r.PathValue("id"))
	if err != nil {
		http.NotFound(w, r)
		return
	}
	if _, err := db.Exec(r.Context(), "DELETE FROM tasks WHERE id = $1", id); err != nil {
		http.Error(w, err.Error(), http.StatusInternalServerError)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func main() {
	dsn := fmt.Sprintf("postgres://%s:%s@%s:5432/%s",
		os.Getenv("DB_USER"), os.Getenv("DB_PASSWORD"), os.Getenv("DB_HOST"), os.Getenv("DB_NAME"))
	ctx := context.Background()

	var err error
	db, err = pgxpool.New(ctx, dsn)
	if err != nil {
		log.Fatal(err)
	}
	_, err = db.Exec(ctx, `CREATE TABLE IF NOT EXISTS tasks (
		id SERIAL PRIMARY KEY,
		title VARCHAR(255) NOT NULL
	)`)
	if err != nil {
		log.Fatal(err)
	}

	mux := http.NewServeMux()
	mux.HandleFunc("GET /{$}", home)
	mux.HandleFunc("GET /tasks", getTasks)
	mux.HandleFunc("POST /tasks", addTask)
	mux.HandleFunc("DELETE /tasks/{id}", deleteTask)

	log.Println("listening on :8080")
	log.Fatal(http.ListenAndServe(":8080", mux))
}
```

## 3. Routes

| Route | Does |
|---|---|
| `GET /` | Welcome message |
| `GET /tasks` | List all tasks |
| `POST /tasks` | Add a task: `{"title": "..."}` |
| `DELETE /tasks/<id>` | Delete a task |

## 4. Go module

Declares the module and the `pgx` driver.

Copy into **`go.mod`**:

```go
module tasks

go 1.22

require github.com/jackc/pgx/v5 v5.7.2

require (
	github.com/jackc/pgpassfile v1.0.0 // indirect
	github.com/jackc/pgservicefile v0.0.0-20240606120523-5a60cdf6a761 // indirect
	github.com/jackc/puddle/v2 v2.2.2 // indirect
	golang.org/x/crypto v0.31.0 // indirect
	golang.org/x/sync v0.10.0 // indirect
	golang.org/x/text v0.21.0 // indirect
)
```

## 5. Checksums (`go.sum`)

`go.sum` is generated, not typed. Skip Go on your machine and let Docker make it:

```bash
docker run --rm -v "$PWD":/src -w /src golang:1.22 go mod tidy
```

If you have Go installed, run `go mod tidy` instead.

## 6. The Dockerfile

Two stages: the first compiles a static binary, the second copies just that binary into a small Alpine image (about 30 MB).

Copy into **`Dockerfile`**:

```dockerfile
# Stage 1: compile a static binary
FROM golang:1.22 AS build
WORKDIR /src
COPY go.mod go.sum ./
RUN go mod download
COPY main.go .
RUN CGO_ENABLED=0 go build -o /app .

# Stage 2: tiny runtime image with just the binary
FROM alpine:3
COPY --from=build /app /app
EXPOSE 8080
CMD ["/app"]
```

## 7. Docker Compose

Runs two containers: `db` (PostgreSQL 16) and `web` (your app). The app waits for the database healthcheck, and is reachable on port **8002**.

Copy into **`docker-compose.yml`**:

```yaml
services:
  db:
    image: postgres:16
    environment:
      POSTGRES_DB: ${DB_NAME}
      POSTGRES_USER: ${DB_USER}
      POSTGRES_PASSWORD: ${DB_PASSWORD}
    volumes:
      - db_data:/var/lib/postgresql/data   # keeps the data when containers are recreated
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -U ${DB_USER} -d ${DB_NAME}"]
      interval: 3s
      timeout: 3s
      retries: 20

  web:
    build: .
    ports:
      - "8002:8080"
    environment:
      DB_HOST: db
      DB_NAME: ${DB_NAME}
      DB_USER: ${DB_USER}
      DB_PASSWORD: ${DB_PASSWORD}
    depends_on:
      db:
        condition: service_healthy   # wait until Postgres accepts connections
    restart: on-failure

volumes:
  db_data:
```

## 8. Passwords

Compose reads these from `.env`. Pick your own values.

Copy into **`.env`**:

```
DB_NAME=tasks
DB_USER=app
DB_PASSWORD=change-me
```

Keep it out of git. Copy into **`.gitignore`**:

```
.env
```

> This repo ships `.env.example` instead. Start with `cp .env.example .env`.

## 9. Run it

```bash
docker compose up --build
```

Wait for `listening on :8080`, then open <http://localhost:8002>.

## 10. Try it

```bash
# add a task
curl -X POST localhost:8002/tasks -H "Content-Type: application/json" -d '{"title":"Buy milk"}'

# list tasks
curl localhost:8002/tasks

# delete a task (use the id from the list)
curl -X DELETE localhost:8002/tasks/1
```

## Stop and clean up

| Command | Does |
|---|---|
| `Ctrl+C` | Stop |
| `docker compose down` | Remove containers (data kept) |
| `docker compose down -v` | Remove containers **and** the database data |
