# Multi-master image (mm)

The `mm` variant builds an image of the multi-master port of Valkey (https://github.com/bet0x/valkey-multimaster) at a pinned
commit. It uses the same template as the official images: the same build flags (TLS, Zstandard, fast_float, systemd on
Debian, libbacktrace on Alpine), the `valkey` user, `tini` and `docker-entrypoint.sh`, and the SBOM in
`/usr/local/valkey.spdx.json`.

Multi-master is experimental. Read `valkey-multimaster-setup.md` of the source repository before you use it.

## Source

The `mm` entry of `versions.json` gives the source:

| Field     | Value                                                         |
|-----------|---------------------------------------------------------------|
| `version` | `mm-<commit>` (`VALKEY_VERSION` in the image, SBOM version)  |
| `base`    | `unstable`: the upstream version whose build options it uses |
| `source`  | the repository (`org.opencontainers.image.source` label)      |
| `commit`  | the full commit (`org.opencontainers.image.revision` label)   |
| `url`     | the GitHub tarball of the commit                              |
| `sha256`  | the SHA256 of the tarball; the build checks it                |

The tarball of a commit has no git metadata, so the build gives the commit to `mkreleasehdr.sh`:
`valkey-server --version` shows `sha=<first 8 characters of the commit>:0`.

To move to another commit, change `version`, `commit`, `url` and `sha256`, then run `./apply-templates.sh mm`.
Get the SHA256 with:

```sh
curl -fsSL https://github.com/bet0x/valkey-multimaster/archive/<commit>.tar.gz | sha256sum
```

`versions.sh` keeps the `mm` entry (it is not in the Valkey hashes file) and only updates the base images.
`generate-stackbrew-library.sh` does not list it: it is not an official image.

## Build

```sh
docker build -t valkey-mm:0f3cdac95-debian -t valkey-mm:latest mm/debian
docker build -t valkey-mm:0f3cdac95-alpine mm/alpine
docker run --rm valkey-mm:latest valkey-server --version
```

## Three-node mesh

`examples/mm/docker-compose.yml` starts three nodes (`node1` to `node3`) on a user-defined network with fixed
addresses (`10.79.0.11` to `10.79.0.13`) and a volume for each node. Each node uses `examples/mm/valkey.conf`
(`active-replica yes`, `multi-master yes`, AOF). The one-shot `mesh` service connects each node to the other two
nodes (`REPLICAOF ADD`). The host ports are `127.0.0.1:7901` to `7903`.

```sh
docker compose -f examples/mm/docker-compose.yml up -d
docker compose -f examples/mm/docker-compose.yml logs mesh

valkey-cli -p 7901 SET k from-node1
valkey-cli -p 7902 GET k
valkey-cli -p 7903 INFO multimaster | head -8
```

Without `valkey-cli` on the host, use `docker exec valkey-mm-node1-1 valkey-cli ...`.
Use another image with `VALKEY_MM_IMAGE=valkey-mm:0f3cdac95-alpine`.

Each node shows `mm_status:ok` and `mm_synced:1` when it is connected to its two peers and has no sync or
repair that waits. `mm_digest` is the convergence check: it is the same on all nodes when they converged (it does
not have the values of strings and list elements). The healthcheck of each node is `mm_ready:1`.

Each node of the example has a fixed origin ID (`multi-master-origin-id` on its command line). The peers know the
writes of a node by this ID, so it must stay the same for the life of the node, and each node must have a different
ID. Make your own IDs with `openssl rand -hex 20` (or set `NODE1_ORIGIN_ID`, `NODE2_ORIGIN_ID`, `NODE3_ORIGIN_ID`).
Without a fixed ID a node uses the ID of its RDB file or of its AOF base, or a new random ID if it has neither: a
node without persistence, or with AOF without an RDB preamble, gets a new ID at each restart, and its peers keep the
old ID as a member that does not answer. Do not change the ID of a node that already has data.

A node keeps its upstreams in its volume (`repl-masters.local`). A node that stops connects again when it starts and
gets the writes of the other nodes:

```sh
docker compose -f examples/mm/docker-compose.yml stop node2
valkey-cli -p 7901 SET k2 while-node2-is-down
docker compose -f examples/mm/docker-compose.yml start node2
valkey-cli -p 7902 GET k2
```

After a restart from the AOF the node does a repair (`mm_restart_repair:1`): a full sync with merge from each
peer. Without AOF (`appendonly no`) a node that stopped with a shutdown save restarts from its RDB without a repair,
but after a crash it loses the writes after its last save that no peer got.

Stop and remove the nodes and their data:

```sh
docker compose -f examples/mm/docker-compose.yml down -v
```
