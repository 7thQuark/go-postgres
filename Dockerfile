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
