#!/bin/bash
# Database Load Testing - Main Entry Point
# Usage: ./run-benchmark.sh <postgres|mariadb> [options]

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

show_help() {
    cat << EOF
Database Load Testing Toolkit

Usage: ./run-benchmark.sh <database-type> [options]

Database Types:
  postgres    Run PostgreSQL benchmark using pgbench (TPC-B style)
  mariadb     Run MariaDB benchmark using sysbench (OLTP style)
  mysql       Alias for mariadb

Common Options:
  --host HOST         Database host (default: localhost)
  --port PORT         Database port (default: 5432/3306)
  --user USER         Database user (default: postgres/root)
  --password PASS     Database password
  --database DB       Database name (default: benchmark)
  --duration SEC      Test duration in seconds (default: 60)
  --tps TPS           Target TPS rate limit (0 = unlimited, default: 0)
  --init              Initialize/prepare the database before running
  --cleanup           Clean up test data after running
  --dry-run           Show commands without executing
  -h, --help          Show this help

PostgreSQL Options:
  --scale N           Scale factor, 100K rows per unit (default: 1)
  --clients N         Number of concurrent clients (default: 10)
  --jobs N            Number of worker threads (default: 2)
  --workload TYPE     tpcb, simple, select (default: tpcb)

MariaDB Options:
  --rows N            Rows per table (default: 100000)
  --tables N          Number of tables (default: 10)
  --threads N         Number of threads (default: 10)
  --workload TYPE     oltp_read_write, oltp_read_only, oltp_write_only (default: oltp_read_write)

Examples:
  # PostgreSQL: 1M rows, 100 TPS target, 2 minute test
  ./run-benchmark.sh postgres --host db.example.com --scale 10 --tps 100 --duration 120

  # MariaDB: 500K rows, 200 TPS target, 5 minute test
  ./run-benchmark.sh mariadb --host db.example.com --rows 500000 --tps 200 --duration 300

  # Initialize, run, and cleanup
  ./run-benchmark.sh postgres --host localhost --init --cleanup --scale 10

EOF
    exit 0
}

if [[ $# -lt 1 ]]; then
    show_help
fi

DB_TYPE="$1"
shift

case "$DB_TYPE" in
    postgres|pg|postgresql)
        exec "$SCRIPT_DIR/pgbench-test.sh" run "$@"
        ;;
    mariadb|mysql|maria)
        exec "$SCRIPT_DIR/sysbench-test.sh" run "$@"
        ;;
    -h|--help|help)
        show_help
        ;;
    *)
        echo "Error: Unknown database type '$DB_TYPE'"
        echo "Use 'postgres' or 'mariadb'"
        exit 1
        ;;
esac
