# Running the server

Start, back up, restore and update, with Docker's commands. Run them from the top of the repository. The settings are listed in the [README](../README.md#backend-optional).

Run one instance only. It answers plain HTTP on port 8080, so put something that does HTTPS in front of it.

## Start

```sh
docker build -t olmi-server server

export SHAREME_API_TOKEN=$(openssl rand -hex 32)   # keep it: the app asks for it
export ANTHROPIC_API_KEY=...                       # without it nothing is read with AI

docker run -d --name olmi-server --restart unless-stopped -p 127.0.0.1:8080:8080 \
  -e SHAREME_API_TOKEN -e ANTHROPIC_API_KEY \
  -e SHAREME_SHARED=on -e SHAREME_SHARED_BACKUP=/backup/shared.db \
  -v olmi-data:/data -v olmi-backup:/backup olmi-server

curl -s http://127.0.0.1:8080/healthz
docker logs olmi-server
```

Without an AI key the server starts, says so once in the log, and answers a post that needs AI as not available. Cached results, posts whose pages describe themselves, and shared collections work as usual.

Leave out the two `SHAREME_SHARED` settings if you don't want shared collections.

The server runs as user 65532. `/data` and `/backup` are its to write in a new volume. A folder of your own mounted there needs `chown 65532:65532` first.

## Back up

A copy holds what people saved for the server to keep. Encrypt it, send it somewhere else, and delete old copies: see [the README](../README.md#backing-up-shared-collections) for how long to keep them.

**Shared collections, while running.** The server writes `/backup/shared.db` at startup, every hour, and within about a minute of someone leaving or being removed. Take that file, never the one in `/data`:

```sh
docker cp olmi-server:/backup/shared.db shared-backup.db
```

**Everything, with a short stop.** The cache, the usage counts and the Instagram connections and waiting posts are in `shareme.db`, which has no copy made while running. Stop the server first, or the copy may be broken:

```sh
docker stop olmi-server
docker cp olmi-server:/data data-backup
docker start olmi-server
```

## Restore

`docker cp` doesn't give the files to the server's user, and the server then stops with `permission denied`. The `chown` puts that right.

**Shared collections**, from `shared-backup.db`:

```sh
docker stop olmi-server
docker cp shared-backup.db olmi-server:/data/shared.db
docker run --rm -v olmi-data:/data alpine chown 65532:65532 /data/shared.db
docker start olmi-server
```

Each collection then waits until its owner's phone has confirmed who is in it.

**Everything**, from `data-backup`. This brings back the usage counts and connections of that moment. It is a snapshot, so set `SHAREME_SHARED_RESTORED` to something new before the first start, and keep it set:

```sh
docker rm -f olmi-server
docker run --rm -v olmi-data:/data -v "$PWD/data-backup:/from:ro" alpine \
  sh -c 'cp /from/*.db /data/ && chown 65532:65532 /data/*.db'
docker run -d --name olmi-server --restart unless-stopped -p 127.0.0.1:8080:8080 \
  -e SHAREME_API_TOKEN -e ANTHROPIC_API_KEY \
  -e SHAREME_SHARED=on -e SHAREME_SHARED_BACKUP=/backup/shared.db \
  -e SHAREME_SHARED_RESTORED=$(date +%F) \
  -v olmi-data:/data -v olmi-backup:/backup olmi-server
```

## Update

Take a copy of everything first. The volumes keep the data while the container is replaced:

```sh
docker build -t olmi-server server
docker rm -f olmi-server
docker run -d --name olmi-server --restart unless-stopped -p 127.0.0.1:8080:8080 \
  -e SHAREME_API_TOKEN -e ANTHROPIC_API_KEY \
  -e SHAREME_SHARED=on -e SHAREME_SHARED_BACKUP=/backup/shared.db \
  -v olmi-data:/data -v olmi-backup:/backup olmi-server
```

Add `SHAREME_SHARED_RESTORED` here too if you have set it.

## What to watch

`/healthz` answers 503 when the server can't write a new 1 MB file next to its databases, as on a full or read-only disk. It tries at most once a minute, so an answer can be a minute old. Restarting the server doesn't make room.

It doesn't check the backup, and a database over 16 MB grows in larger steps, so also watch the free space. In the log:

| In the log | What it means |
|---|---|
| `no AI key` | Nothing is read with AI until `ANTHROPIC_API_KEY` is set and the container is made again |
| `can't write the data folder` | Why `/healthz` answers 503 |
| `no space left on device` | The disk is full. Changes to shared collections are refused until there is room |
| `result not kept` | A read wasn't cached, so the next person to send that link is another model call. The disk or the cache is full, or the result is too big |
| `back up shared collections` | No fresh copy is being made |
| `permission denied` or `read-only file system` at startup | The server can't write its volume and has stopped |
