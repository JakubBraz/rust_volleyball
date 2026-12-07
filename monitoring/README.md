# Monitoring

Metrics for the game server: Prometheus collects them on the VM and Grafana shows them.

```
VM (Azure, Poland Central)
├── game server (starter) ── /metrics on 127.0.0.1:9000 ─┐
├── node_exporter ────────── /metrics on 127.0.0.1:9100 ─┤  scraped every 15 s
└── Prometheus ── 127.0.0.1:9090, 30 days local storage ◄┘
        │
        └── remote_write ──► Grafana Cloud (dashboards, ~14 days on the free tier)

Your PC ── ssh -L 9090:localhost:9090 ──► VM   (no monitoring port is open to the internet)
```

```
monitoring/
├── prometheus/prometheus.yml       Prometheus config (scrape targets, remote_write)
└── grafana/dashboards/volleyball.json   "Volleyball server" dashboard
```

## Metrics

The game server exposes them with the [`metrics`](https://crates.io/crates/metrics) crate and
[`metrics-exporter-prometheus`](https://crates.io/crates/metrics-exporter-prometheus), set up in
`rust_volleyball/src/bin/starter.rs`.

| Metric | Type | Labels | Recorded in |
|---|---|---|---|
| `volleyball_active_boards` | gauge | — | `server_logic.rs`, every tick. Includes the lobby board of a player waiting alone. |
| `volleyball_match_started_total` | counter | — | `server_logic.rs`, when the second player joins a board |
| `volleyball_server_tick_duration_seconds` | histogram | `le` | `server_logic.rs`, every logic tick (100 Hz, so the budget is 10 ms) |
| `volleyball_packets_received_total` | counter | `transport` | `udp_server.rs`, `tcp_server.rs`, `ws_server.rs` |
| `volleyball_packets_sent_total` | counter | `transport` | `ReplyTo::send` (udp), `tcp_server.rs`, `ws_server.rs` |
| `volleyball_connections_total` | counter | `transport`, `os` | `tcp_server.rs`, `ws_server.rs`, on the player ID request |

- `transport`: `udp` and `tcp` = desktop client, `ws` = web client (WebSocket).
- `os`: `windows`, `macos`, `linux`, `android`, `ios`, `web`, `other`, `unknown`. The client sends it
  in byte 24 of the player ID request (see the protocol section in `CLAUDE.md`). `unknown` = clients
  older than that field.
- The tick histogram has fixed buckets from 5 µs to 25 ms, with an edge exactly at the 10 ms budget.
  They're set with `set_buckets_for_metric` in `starter.rs`. Without them the exporter would
  produce a summary instead.

Prometheus adds `job`, `instance` and the labels from `prometheus.yml` to every series, plus an
`up` series per target (1 = scrape worked).

node_exporter adds the VM's own metrics (`node_*`): CPU, memory, disk, network.

### Conventions

- Names: `volleyball_` prefix, snake_case, base units (`_seconds`, `_bytes`), `_total` on counters.
- Label values come from small fixed sets. Never use player IDs, board IDs, IP addresses or raw
  strings as labels: every new value creates a new time series.
- Rare counters are registered at 0 at startup (`.absolute(0)`, see `starter.rs`). Otherwise
  Prometheus never sees the first event, and `increase()` misses it.
- Renaming a metric loses its history (the new name starts empty) and breaks dashboards, so pick
  names carefully.

## Setup on the VM (Ubuntu 24.04)

### Prometheus

Use the official 3.x binary from https://prometheus.io/download/ (Ubuntu's `apt` package is 2.45).

```bash
sudo useradd --system --user-group --no-create-home --shell /usr/sbin/nologin prometheus
# download and verify prometheus-<version>.linux-amd64.tar.gz, then:
sudo cp prometheus-<version>.linux-amd64/{prometheus,promtool} /usr/local/bin/
sudo mkdir -p /etc/prometheus /var/lib/prometheus
sudo chown prometheus:prometheus /var/lib/prometheus
sudo cp ~/rust_volleyball/monitoring/prometheus/prometheus.yml /etc/prometheus/
promtool check config /etc/prometheus/prometheus.yml
```

`/etc/systemd/system/prometheus.service`:

```ini
[Unit]
Description=Prometheus
Wants=network-online.target
After=network-online.target

[Service]
User=prometheus
Group=prometheus
ExecStart=/usr/local/bin/prometheus \
  --config.file=/etc/prometheus/prometheus.yml \
  --storage.tsdb.path=/var/lib/prometheus \
  --storage.tsdb.retention.time=30d \
  --web.listen-address=127.0.0.1:9090
ExecReload=/bin/kill -HUP $MAINPID
Restart=on-failure

[Install]
WantedBy=multi-user.target
```

```bash
sudo systemctl daemon-reload
sudo systemctl enable --now prometheus
curl http://127.0.0.1:9090/-/ready
```

After you change the config: copy it again, run `promtool check config`, then
`sudo systemctl reload prometheus`.

### node_exporter

```bash
sudo apt install prometheus-node-exporter
```

In `/etc/default/prometheus-node-exporter`, change the existing `ARGS=""` line to
`ARGS="--web.listen-address=127.0.0.1:9100"`, then run
`sudo systemctl restart prometheus-node-exporter`.

### Grafana Cloud

Prometheus forwards everything it scrapes to Grafana Cloud with `remote_write` (see
`prometheus.yml`). The API token is **not** in the repo. It lives in a file on the VM:

```bash
sudo nano /etc/prometheus/grafana_cloud_token      # only the token
sudo chown prometheus:prometheus /etc/prometheus/grafana_cloud_token
sudo chmod 600 /etc/prometheus/grafana_cloud_token
```

The remote write URL and username come from the Grafana Cloud stack's Prometheus details.

### Checks

```bash
curl -s http://127.0.0.1:9000/metrics | grep volleyball_   # game server exporter
curl -s http://127.0.0.1:9100/metrics | grep node_memory_MemTotal
sudo ss -tlnp | grep -E '9000|9090|9100'                    # all on 127.0.0.1
```

In the Prometheus UI, **Status → Target health** should show `rust_volleyball` and `node` as UP.

## Accessing the UIs

Everything listens on `127.0.0.1` only. That's deliberate: Prometheus and the exporters have no
login. Reach them through an SSH tunnel:

```bash
ssh -N -L 9090:localhost:9090 -L 9000:localhost:9000 azureuser@rustvolleyball.polandcentral.cloudapp.azure.com
```

Then open http://localhost:9090 (Prometheus) or http://localhost:9000/metrics (raw exporter output).
Don't open these ports in the Azure NSG.

## Dashboard

`grafana/dashboards/volleyball.json` ("Volleyball server", uid `volleyball-server`):

- **Overview:** server up/down, active boards, matches started, tick budget used (p99), packets
  sent, restarts.
- **Server performance:** tick duration p50/p90/p99/average (log scale, 10 ms budget line), tick
  rate, tick duration heatmap.
- **Games:** active boards over time, matches started per hour.
- **Players:** connections by OS, web vs desktop, connections per hour by OS.
- **Network:** packets received and sent by transport, packets sent per board.

It picks its data source through a `Data source` variable, so the same JSON works in Grafana Cloud
and in a self-hosted Grafana. The `Server` variable filters by `instance`, ready for more servers.

**Import:** Grafana → Dashboards → New → Import → upload the JSON. Importing again overwrites it,
because the uid is the same.

**Workflow:** the repo is the source of truth. After changing the dashboard in the UI, copy
**Edit → Settings → JSON Model** back into `volleyball.json` and commit it.

The "Node Exporter Full" community dashboard (grafana.com ID
[1860](https://grafana.com/grafana/dashboards/1860)) covers the VM's own metrics. Import it by ID.

## Useful queries

In Grafana, use `$__rate_interval` as the `rate()`/`increase()` window in time series, and
`$__range` in single-value (Stat) panels with query type *Instant*. In the Prometheus UI, use a
fixed window such as `[5m]` instead.

| What | Query |
|---|---|
| Server up | `up{job="rust_volleyball"}` |
| Restarts in the range | `resets(volleyball_server_tick_duration_seconds_count[$__range])` |
| Tick rate (≈ 100) | `rate(volleyball_server_tick_duration_seconds_count[$__rate_interval])` |
| Tick p99 | `histogram_quantile(0.99, sum by (le) (rate(volleyball_server_tick_duration_seconds_bucket[$__rate_interval])))` |
| Average tick | `rate(volleyball_server_tick_duration_seconds_sum[$__rate_interval]) / rate(volleyball_server_tick_duration_seconds_count[$__rate_interval])` |
| % of ticks over the 10 ms budget | `100 * (1 - sum(rate(volleyball_server_tick_duration_seconds_bucket{le="0.01"}[$__rate_interval])) / sum(rate(volleyball_server_tick_duration_seconds_count[$__rate_interval])))` |
| Matches in the range | `increase(volleyball_match_started_total[$__range])` |
| Packets sent by transport | `sum by (transport) (rate(volleyball_packets_sent_total[$__rate_interval]))` |
| Packets sent per board (≈ 120 per match) | `sum(rate(volleyball_packets_sent_total[$__rate_interval])) / (sum(volleyball_active_boards) > 0)` |
| Connections by OS | `sum by (os) (increase(volleyball_connections_total[$__range]))` |
| VM CPU % | `100 * (1 - avg(rate(node_cpu_seconds_total{mode="idle"}[$__rate_interval])))` |
| VM CPU steal % | `100 * avg(rate(node_cpu_seconds_total{mode="steal"}[$__rate_interval]))` |
| VM memory used % | `100 * (1 - node_memory_MemAvailable_bytes / node_memory_MemTotal_bytes)` |
| VM disk used % | `100 * (1 - node_filesystem_avail_bytes{mountpoint="/"} / node_filesystem_size_bytes{mountpoint="/"})` |

Notes:

- `increase()` often returns fractions (e.g. 2.86 matches). It extrapolates to the edges of the
  window. That's expected.
- Counters reset to 0 when the server restarts. `rate()` and `increase()` handle that; never graph
  a raw counter.
- A histogram can only estimate quantiles between bucket edges, and it has no exact maximum.
- In a time series, each point summarizes only the window before it. Keep the window at least as
  long as the step between points, or data between points is skipped. `$__rate_interval` does that
  automatically.

## Open TODOs

- Metric names: `volleyball_active_boards` and `volleyball_match_started_total` don't use the
  `server_` part that `volleyball_server_tick_duration_seconds` has. Pick one style.
- Labels in `prometheus.yml`: the `rust_volleyball` job has `game: volleyball`, the `node` job has
  `region: polandcentral`. Give both jobs a `region` label before adding more servers.
- Register `volleyball_match_started_total` at 0 at startup, like the connection counters.
- Count invalid packets by reason (bad size / bad magic / unknown opcode), which needs a
  `ParseError` with variants.
- Process metrics (CPU and memory of the game server itself): `metrics-process` still depends on
  `metrics` 0.24. Add it once it supports 0.25.
- Alerting, at least for `up{job="rust_volleyball"} == 0`: the game server isn't a systemd service
  and doesn't restart after a reboot.
- A public (shared) dashboard link in the main README.
