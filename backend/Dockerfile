# syntax=docker/dockerfile:1

# Build stage: compile a static Linux binary.
FROM golang:1.27-alpine AS build
WORKDIR /src
RUN apk add --no-cache ca-certificates
COPY go.mod go.sum ./
RUN go mod download
COPY . .
RUN CGO_ENABLED=0 GOOS=linux go build -trimpath -ldflags="-s -w" -o /out/backend-api .

# Runtime stage: minimal distroless image running as a non root user.
FROM gcr.io/distroless/static-debian12:nonroot
WORKDIR /app
COPY --from=build /out/backend-api /app/backend-api
ENV PORT=8080 \
    LOG_FORMAT=json \
    LOG_LEVEL=INFO \
    GIN_MODE=release
EXPOSE 8080
USER nonroot:nonroot
ENTRYPOINT ["/app/backend-api"]
