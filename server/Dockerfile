# syntax=docker/dockerfile:1
FROM golang:1.27.5-alpine@sha256:8a75a689dd0c842764e6df05ff6d8a06fd2c2824f3668352f747bef28e6b39fa AS build
WORKDIR /src
COPY go.mod go.sum ./
RUN go mod download
COPY . .
RUN CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o /out/shareme-server ./cmd/shareme-server && mkdir /out/data /out/backup

FROM gcr.io/distroless/static-debian12:nonroot@sha256:afa5c872c891853ca7fcf1f12c3edb23f7eeef36189728842dd51042ff57f7ab
COPY --from=build /out/shareme-server /shareme-server
# Mount a volume at /data so the shared cache, usage counters and shared collections survive restarts,
# and another at /backup for SHAREME_SHARED_BACKUP=/backup/shared.db.
COPY --from=build --chown=nonroot:nonroot /out/data /data
COPY --from=build --chown=nonroot:nonroot /out/backup /backup
ENV SHAREME_DATA=/data/shareme.db SHAREME_SHARED_DATA=/data/shared.db
VOLUME ["/data", "/backup"]
EXPOSE 8080
USER nonroot:nonroot
ENTRYPOINT ["/shareme-server"]
