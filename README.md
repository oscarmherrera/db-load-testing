# Database Load Testing Toolkit

A comprehensive load testing toolkit for PostgreSQL and MariaDB databases using industry-standard benchmarking tools.

## Features

- **PostgreSQL**: Uses `pgbench` for TPC-B style benchmarks
- **MariaDB/MySQL**: Uses `sysbench` for equivalent OLTP benchmarks
- **Configurable**: Scale factor (rows), TPS rate limiting, duration, connections
- **Docker-based**: No local installation required
- **Kubernetes support**: Run tests against K8s-deployed databases

## Quick Start

```bash
# PostgreSQL TPC-B benchmark with 1M rows, 100 TPS target
./run-benchmark.sh postgres \
  --host localhost \
  --scale 10 \
  --tps 100 \
  --duration 60

# MariaDB OLTP benchmark with 1M rows, 200 TPS target
./run-benchmark.sh mariadb \
  --host localhost \
  --scale 10 \
  --tps 200 \
  --duration 60
```

## Installation

### Prerequisites

- Docker (for containerized execution)
- OR local installation of:
  - `pgbench` (comes with PostgreSQL)
  - `sysbench` (for MariaDB/MySQL)

### Local Installation

```bash
# macOS
brew install postgresql sysbench

# Ubuntu/Debian
apt-get install postgresql-contrib sysbench

# RHEL/CentOS
yum install postgresql-contrib sysbench
```

## Usage

### PostgreSQL (pgbench)

```bash
# Initialize database with scale factor 10 (1M rows)
./pgbench-test.sh init --host localhost --scale 10

# Run TPC-B benchmark
./pgbench-test.sh run --host localhost --clients 10 --duration 60 --tps 100

# Run with specific workload
./pgbench-test.sh run --host localhost --workload tpcb --scale 10 --duration 120

# Cleanup
./pgbench-test.sh cleanup --host localhost
```

### MariaDB (sysbench)

```bash
# Initialize database with 1M rows
./sysbench-test.sh init --host localhost --rows 1000000

# Run OLTP benchmark
./sysbench-test.sh run --host localhost --threads 10 --duration 60 --tps 200

# Run read-only workload
./sysbench-test.sh run --host localhost --workload oltp_read_only --duration 120

# Cleanup
./sysbench-test.sh cleanup --host localhost
```

## Parameters

### Common Parameters

| Parameter | Description | Default |
|-----------|-------------|---------|
| `--host` | Database host | localhost |
| `--port` | Database port | 5432 (PG) / 3306 (MariaDB) |
| `--user` | Database user | postgres / root |
| `--password` | Database password | (empty) |
| `--database` | Database name | benchmark |
| `--duration` | Test duration in seconds | 60 |
| `--tps` | Target TPS (0 = unlimited) | 0 |

### PostgreSQL Specific

| Parameter | Description | Default |
|-----------|-------------|---------|
| `--scale` | Scale factor (100K rows per unit) | 1 |
| `--clients` | Number of concurrent clients | 10 |
| `--jobs` | Number of worker threads | 2 |
| `--workload` | Workload type: tpcb, simple, select | tpcb |

### MariaDB Specific

| Parameter | Description | Default |
|-----------|-------------|---------|
| `--rows` | Number of rows per table | 100000 |
| `--tables` | Number of tables | 10 |
| `--threads` | Number of threads | 10 |
| `--workload` | oltp_read_write, oltp_read_only, oltp_write_only | oltp_read_write |

## Scale Factor Reference

### PostgreSQL (pgbench)

| Scale | Rows (pgbench_accounts) | Approx Size |
|-------|-------------------------|-------------|
| 1 | 100,000 | ~15 MB |
| 10 | 1,000,000 | ~150 MB |
| 100 | 10,000,000 | ~1.5 GB |
| 1000 | 100,000,000 | ~15 GB |

### MariaDB (sysbench)

| Tables | Rows/Table | Total Rows | Approx Size |
|--------|------------|------------|-------------|
| 10 | 100,000 | 1,000,000 | ~200 MB |
| 10 | 1,000,000 | 10,000,000 | ~2 GB |
| 10 | 10,000,000 | 100,000,000 | ~20 GB |

## TPC-B Benchmark

The TPC-B benchmark simulates a banking system with:
- Account balance updates
- Teller and branch balance tracking
- Transaction history logging

Each transaction performs:
1. UPDATE account balance
2. SELECT account row
3. UPDATE teller balance
4. UPDATE branch balance
5. INSERT transaction history

## Kubernetes Usage

```bash
# Port-forward to PostgreSQL
kubectl port-forward svc/postgresql -n database 5432:5432 &

# Run benchmark
./run-benchmark.sh postgres --host localhost --scale 10 --duration 120

# Port-forward to MariaDB
kubectl port-forward svc/mariadb -n database 3306:3306 &

# Run benchmark
./run-benchmark.sh mariadb --host localhost --rows 1000000 --duration 120
```

## Docker Usage

```bash
# Run PostgreSQL benchmark in container
docker run --rm -it --network host \
  ghcr.io/oscarmherrera/db-load-testing:latest \
  postgres --host host.docker.internal --scale 10

# Run MariaDB benchmark in container
docker run --rm -it --network host \
  ghcr.io/oscarmherrera/db-load-testing:latest \
  mariadb --host host.docker.internal --rows 1000000
```

## Output

Results are saved to `./results/` directory:
- `results/postgres_<timestamp>.json` - PostgreSQL results
- `results/mariadb_<timestamp>.json` - MariaDB results
- `results/summary.csv` - Aggregated results

## License

MIT License
