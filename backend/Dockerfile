# syntax=docker/dockerfile:1
# Build context: the backend/ directory.
FROM golang:1.24-alpine AS build
WORKDIR /src
ENV CGO_ENABLED=0 GOTOOLCHAIN=local
COPY go.mod go.sum ./
RUN go mod download
COPY . .
RUN go build -trimpath -ldflags="-s -w" -o /out/server ./cmd/server \
 && go build -trimpath -ldflags="-s -w" -o /out/seed ./cmd/seed \
 && mkdir -p /out/data/storage

FROM gcr.io/distroless/static-debian12:nonroot
WORKDIR /app
COPY --from=build /out/server /out/seed /app/
# Writable data dir (local storage driver, Apple root CA cache); a named
# volume mounted here inherits the nonroot ownership.
COPY --from=build --chown=nonroot:nonroot /out/data /data
ENV HTTP_ADDR=:8080 LOCAL_STORAGE_DIR=/data/storage
EXPOSE 8080
USER nonroot:nonroot
ENTRYPOINT ["/app/server"]
