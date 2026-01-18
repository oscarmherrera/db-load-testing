#!/bin/bash
# MariaDB/MySQL Load Testing with sysbench
# Supports OLTP benchmarks with configurable rows and TPS

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Default values
HOST="localhost"
PORT="3306"
USER="root"
PASSWORD=""
DATABASE="benchmark"
ROWS=100000
TABLES=10
THREADS=10
DURATION=60
TPS=0
WORKLOAD="oltp_read_write"
DO_INIT=false
DO_CLEANUP=false
DRY_RUN=false
USE_DOCKER=false
RESULTS_DIR="$SCRIPT_DIR/results"

show_help() {
    cat << EOF
MariaDB/MySQL Load Testing with sysbench (OLTP Style)

Usage: ./sysbench-test.sh <command> [options]

Commands:
  init      Initialize/prepare the benchmark database
  run       Run the benchmark (optionally with --init and/or --cleanup)
  cleanup   Remove benchmark tables

Options:
  --host HOST         Database host (default: localhost)
  --port PORT         Database port (default: 3306)
  --user USER         Database user (default: root)
  --password PASS     Database password (default: empty)
  --database DB       Database name (default: benchmark)
  --rows N            Rows per table (default: 100000)
  --tables N          Number of tables (default: 10)
  --threads N         Number of threads (default: 10)
  --duration SEC      Test duration in seconds (default: 60)
  --tps TPS           Target TPS rate limit, 0=unlimited (default: 0)
  --workload TYPE     Workload type (default: oltp_read_write)
  --init              Initialize database before running
  --cleanup           Cleanup after running
  --docker            Use Docker to run sysbench
  --dry-run           Show commands without executing
  -h, --help          Show this help

Workload Types:
  oltp_read_write    Mixed read/write OLTP workload (default)
  oltp_read_only     Read-only OLTP workload
  oltp_write_only    Write-only OLTP workload
  oltp_point_select  Point SELECT queries only
  oltp_update_index  UPDATE with indexed column
  oltp_insert        INSERT operations only
  oltp_delete        DELETE operations only

Scale Reference:
  10 tables × 100,000 rows = 1,000,000 total rows (~200 MB)
  10 tables × 1,000,000 rows = 10,000,000 total rows (~2 GB)

Examples:
  # Initialize with 1M rows total
  ./sysbench-test.sh init --host localhost --rows 100000 --tables 10

  # Run 2-minute benchmark at 200 TPS
  ./sysbench-test.sh run --host localhost --duration 120 --tps 200

  # Full cycle: init, run, cleanup
  ./sysbench-test.sh run --host localhost --init --cleanup --rows 500000

EOF
    exit 0
}

parse_args() {
    local cmd="${1:-}"
    shift || true
    
    case "$cmd" in
        init) DO_INIT=true ;;
        run) ;;
        cleanup) DO_CLEANUP=true; return ;;
        -h|--help|help|"") show_help ;;
        *) echo "Unknown command: $cmd"; exit 1 ;;
    esac
    
    while [[ $# -gt 0 ]]; do
        case $1 in
            --host) HOST="$2"; shift 2 ;;
            --port) PORT="$2"; shift 2 ;;
            --user) USER="$2"; shift 2 ;;
            --password) PASSWORD="$2"; shift 2 ;;
            --database) DATABASE="$2"; shift 2 ;;
            --rows) ROWS="$2"; shift 2 ;;
            --tables) TABLES="$2"; shift 2 ;;
            --threads) THREADS="$2"; shift 2 ;;
            --duration) DURATION="$2"; shift 2 ;;
            --tps) TPS="$2"; shift 2 ;;
            --workload) WORKLOAD="$2"; shift 2 ;;
            --init) DO_INIT=true; shift ;;
            --cleanup) DO_CLEANUP=true; shift ;;
            --docker) USE_DOCKER=true; shift ;;
            --dry-run) DRY_RUN=true; shift ;;
            -h|--help) show_help ;;
            *) echo "Unknown option: $1"; exit 1 ;;
        esac
    done
}

build_connection_args() {
    echo "--mysql-host=$HOST --mysql-port=$PORT --mysql-user=$USER --mysql-password=$PASSWORD --mysql-db=$DATABASE"
}

run_sysbench() {
    local args=("$@")
    
    if [[ "$USE_DOCKER" == "true" ]]; then
        local docker_args=(
            docker run --rm -it
            --network host
            severalnines/sysbench
            "${args[@]}"
        )
        if [[ "$DRY_RUN" == "true" ]]; then
            echo "[DRY-RUN] ${docker_args[*]}"
        else
            "${docker_args[@]}"
        fi
    else
        if [[ "$DRY_RUN" == "true" ]]; then
            echo "[DRY-RUN] sysbench ${args[*]}"
        else
            sysbench "${args[@]}"
        fi
    fi
}

check_sysbench() {
    if [[ "$USE_DOCKER" == "true" ]]; then
        if ! command -v docker &>/dev/null; then
            echo "Error: Docker not found. Install Docker or use --no-docker"
            exit 1
        fi
        return 0
    fi
    
    if ! command -v sysbench &>/dev/null; then
        echo "Error: sysbench not found."
        echo "Install with: brew install sysbench (macOS) or apt install sysbench (Linux)"
        echo "Or use --docker to run in a container"
        exit 1
    fi
}

create_database() {
    echo "📦 Creating database '$DATABASE' if not exists..."
    
    if [[ "$DRY_RUN" == "true" ]]; then
        echo "[DRY-RUN] mysql -h $HOST -P $PORT -u $USER -e \"CREATE DATABASE IF NOT EXISTS $DATABASE\""
    else
        if command -v mysql &>/dev/null; then
            mysql -h "$HOST" -P "$PORT" -u "$USER" ${PASSWORD:+-p"$PASSWORD"} -e "CREATE DATABASE IF NOT EXISTS $DATABASE" 2>/dev/null || true
        elif command -v mariadb &>/dev/null; then
            mariadb -h "$HOST" -P "$PORT" -u "$USER" ${PASSWORD:+-p"$PASSWORD"} -e "CREATE DATABASE IF NOT EXISTS $DATABASE" 2>/dev/null || true
        else
            echo "   Warning: mysql/mariadb client not found, assuming database exists"
        fi
    fi
}

do_init() {
    local total_rows=$((TABLES * ROWS))
    echo "🔧 Initializing MariaDB benchmark database..."
    echo "   Host: $HOST:$PORT"
    echo "   Database: $DATABASE"
    echo "   Tables: $TABLES"
    echo "   Rows per table: $ROWS"
    echo "   Total rows: $total_rows"
    echo ""
    
    create_database
    
    local init_args=(
        "$WORKLOAD"
        $(build_connection_args)
        --tables="$TABLES"
        --table-size="$ROWS"
        prepare
    )
    
    run_sysbench "${init_args[@]}"
    
    echo ""
    echo "✅ Database initialized with $total_rows rows across $TABLES tables"
}

do_run() {
    local total_rows=$((TABLES * ROWS))
    echo "🚀 Running MariaDB OLTP Benchmark..."
    echo "   Host: $HOST:$PORT"
    echo "   Database: $DATABASE"
    echo "   Tables: $TABLES × $ROWS rows = $total_rows total"
    echo "   Threads: $THREADS"
    echo "   Duration: ${DURATION}s"
    echo "   Target TPS: $([ "$TPS" -eq 0 ] && echo "unlimited" || echo "$TPS")"
    echo "   Workload: $WORKLOAD"
    echo ""
    
    # Build run arguments
    local run_args=(
        "$WORKLOAD"
        $(build_connection_args)
        --tables="$TABLES"
        --table-size="$ROWS"
        --threads="$THREADS"
        --time="$DURATION"
        --report-interval=5
    )
    
    # Add TPS rate limit if specified
    if [[ "$TPS" -gt 0 ]]; then
        run_args+=(--rate="$TPS")
    fi
    
    run_args+=(run)
    
    # Create results directory
    mkdir -p "$RESULTS_DIR"
    local timestamp
    timestamp=$(date +%Y%m%d_%H%M%S)
    local result_file="$RESULTS_DIR/mariadb_${timestamp}.txt"
    
    echo "📊 Running benchmark..."
    echo ""
    
    if [[ "$DRY_RUN" == "true" ]]; then
        run_sysbench "${run_args[@]}"
    else
        run_sysbench "${run_args[@]}" 2>&1 | tee "$result_file"
        
        echo ""
        echo "📁 Results saved to: $result_file"
        
        # Extract and display summary
        echo ""
        echo "📈 Summary:"
        grep -E "(transactions:|queries:|Latency|95th percentile)" "$result_file" || true
    fi
}

do_cleanup() {
    echo "🧹 Cleaning up benchmark tables..."
    
    local cleanup_args=(
        "$WORKLOAD"
        $(build_connection_args)
        --tables="$TABLES"
        cleanup
    )
    
    run_sysbench "${cleanup_args[@]}"
    
    echo "✅ Cleanup complete"
}

main() {
    parse_args "$@"
    check_sysbench
    
    if [[ "$DO_INIT" == "true" ]] && [[ "$DO_CLEANUP" != "true" || -z "${1:-}" || "$1" != "cleanup" ]]; then
        do_init
        echo ""
    fi
    
    # If command was just 'cleanup', only cleanup
    if [[ "${1:-}" == "cleanup" ]]; then
        do_cleanup
        exit 0
    fi
    
    # If command was 'init' only, don't run benchmark
    if [[ "${1:-}" == "init" ]]; then
        exit 0
    fi
    
    # Run the benchmark
    do_run
    
    if [[ "$DO_CLEANUP" == "true" ]]; then
        echo ""
        do_cleanup
    fi
}

main "$@"
