#!/bin/bash
# PostgreSQL Load Testing with pgbench
# Supports TPC-B style benchmarks with configurable scale and TPS

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Default values
HOST="localhost"
PORT="5432"
USER="postgres"
PASSWORD=""
DATABASE="benchmark"
SCALE=1
CLIENTS=10
JOBS=2
DURATION=60
TPS=0
WORKLOAD="tpcb"
DO_INIT=false
DO_CLEANUP=false
DRY_RUN=false
USE_DOCKER=false
RESULTS_DIR="$SCRIPT_DIR/results"

show_help() {
    cat << EOF
PostgreSQL Load Testing with pgbench (TPC-B Style)

Usage: ./pgbench-test.sh <command> [options]

Commands:
  init      Initialize/prepare the benchmark database
  run       Run the benchmark (optionally with --init and/or --cleanup)
  cleanup   Remove benchmark tables

Options:
  --host HOST         Database host (default: localhost)
  --port PORT         Database port (default: 5432)
  --user USER         Database user (default: postgres)
  --password PASS     Database password (default: empty)
  --database DB       Database name (default: benchmark)
  --scale N           Scale factor: 100,000 rows per unit (default: 1)
  --clients N         Number of concurrent clients (default: 10)
  --jobs N            Number of worker threads (default: 2)
  --duration SEC      Test duration in seconds (default: 60)
  --tps TPS           Target TPS rate limit, 0=unlimited (default: 0)
  --workload TYPE     Workload type: tpcb, simple, select (default: tpcb)
  --init              Initialize database before running
  --cleanup           Cleanup after running
  --docker            Use Docker to run pgbench
  --dry-run           Show commands without executing
  -h, --help          Show this help

Scale Factor Reference:
  Scale 1   = 100,000 rows (~15 MB)
  Scale 10  = 1,000,000 rows (~150 MB)
  Scale 100 = 10,000,000 rows (~1.5 GB)

Examples:
  # Initialize with 1M rows
  ./pgbench-test.sh init --host localhost --scale 10

  # Run 2-minute benchmark at 100 TPS
  ./pgbench-test.sh run --host localhost --duration 120 --tps 100

  # Full cycle: init, run, cleanup
  ./pgbench-test.sh run --host localhost --init --cleanup --scale 10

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
            --scale) SCALE="$2"; shift 2 ;;
            --clients) CLIENTS="$2"; shift 2 ;;
            --jobs) JOBS="$2"; shift 2 ;;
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

build_connection_string() {
    local conn=""
    [[ -n "$HOST" ]] && conn="$conn -h $HOST"
    [[ -n "$PORT" ]] && conn="$conn -p $PORT"
    [[ -n "$USER" ]] && conn="$conn -U $USER"
    [[ -n "$DATABASE" ]] && conn="$conn $DATABASE"
    echo "$conn"
}

run_pgbench() {
    local args=("$@")
    
    if [[ "$USE_DOCKER" == "true" ]]; then
        local docker_args=(
            docker run --rm -it
            --network host
            -e PGPASSWORD="$PASSWORD"
            postgres:16-alpine
            pgbench "${args[@]}"
        )
        if [[ "$DRY_RUN" == "true" ]]; then
            echo "[DRY-RUN] ${docker_args[*]}"
        else
            "${docker_args[@]}"
        fi
    else
        if [[ "$DRY_RUN" == "true" ]]; then
            echo "[DRY-RUN] PGPASSWORD=*** pgbench ${args[*]}"
        else
            PGPASSWORD="$PASSWORD" pgbench "${args[@]}"
        fi
    fi
}

check_pgbench() {
    if [[ "$USE_DOCKER" == "true" ]]; then
        if ! command -v docker &>/dev/null; then
            echo "Error: Docker not found. Install Docker or use --no-docker"
            exit 1
        fi
        return 0
    fi
    
    if ! command -v pgbench &>/dev/null; then
        echo "Error: pgbench not found."
        echo "Install with: brew install postgresql (macOS) or apt install postgresql-contrib (Linux)"
        echo "Or use --docker to run in a container"
        exit 1
    fi
}

create_database() {
    echo "📦 Creating database '$DATABASE' if not exists..."
    
    local create_sql="SELECT 'CREATE DATABASE $DATABASE' WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = '$DATABASE')\gexec"
    
    if [[ "$DRY_RUN" == "true" ]]; then
        echo "[DRY-RUN] psql -h $HOST -p $PORT -U $USER -d postgres -c \"...\""
    else
        PGPASSWORD="$PASSWORD" psql -h "$HOST" -p "$PORT" -U "$USER" -d postgres -c \
            "SELECT 'CREATE DATABASE $DATABASE' WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = '$DATABASE')" \
            2>/dev/null | grep -q "CREATE DATABASE" && \
        PGPASSWORD="$PASSWORD" psql -h "$HOST" -p "$PORT" -U "$USER" -d postgres -c \
            "CREATE DATABASE $DATABASE" 2>/dev/null || true
    fi
}

do_init() {
    local rows=$((SCALE * 100000))
    echo "🔧 Initializing PostgreSQL benchmark database..."
    echo "   Host: $HOST:$PORT"
    echo "   Database: $DATABASE"
    echo "   Scale: $SCALE (${rows} rows)"
    echo ""
    
    create_database
    
    local init_args=(
        -i
        -s "$SCALE"
        $(build_connection_string)
    )
    
    run_pgbench "${init_args[@]}"
    
    echo ""
    echo "✅ Database initialized with $rows rows"
}

do_run() {
    local rows=$((SCALE * 100000))
    echo "🚀 Running PostgreSQL TPC-B Benchmark..."
    echo "   Host: $HOST:$PORT"
    echo "   Database: $DATABASE"
    echo "   Scale: $SCALE (${rows} rows)"
    echo "   Clients: $CLIENTS"
    echo "   Duration: ${DURATION}s"
    echo "   Target TPS: $([ "$TPS" -eq 0 ] && echo "unlimited" || echo "$TPS")"
    echo "   Workload: $WORKLOAD"
    echo ""
    
    # Build run arguments
    local run_args=(
        -c "$CLIENTS"
        -j "$JOBS"
        -T "$DURATION"
        --progress=5
    )
    
    # Add TPS rate limit if specified
    if [[ "$TPS" -gt 0 ]]; then
        run_args+=(-R "$TPS")
    fi
    
    # Add workload-specific options
    case "$WORKLOAD" in
        tpcb)
            # Default TPC-B workload (no extra flags needed)
            ;;
        simple)
            run_args+=(-S)  # Simple select-only
            ;;
        select)
            run_args+=(-S -n)  # Select-only, no vacuum
            ;;
        *)
            echo "Warning: Unknown workload '$WORKLOAD', using default TPC-B"
            ;;
    esac
    
    # Add connection string
    run_args+=($(build_connection_string))
    
    # Create results directory
    mkdir -p "$RESULTS_DIR"
    local timestamp
    timestamp=$(date +%Y%m%d_%H%M%S)
    local result_file="$RESULTS_DIR/postgres_${timestamp}.txt"
    
    echo "📊 Running benchmark..."
    echo ""
    
    if [[ "$DRY_RUN" == "true" ]]; then
        run_pgbench "${run_args[@]}"
    else
        run_pgbench "${run_args[@]}" 2>&1 | tee "$result_file"
        
        echo ""
        echo "📁 Results saved to: $result_file"
        
        # Extract and display summary
        echo ""
        echo "📈 Summary:"
        grep -E "(number of transactions|latency average|tps|initial connection time)" "$result_file" || true
    fi
}

do_cleanup() {
    echo "🧹 Cleaning up benchmark tables..."
    
    local cleanup_sql="DROP TABLE IF EXISTS pgbench_accounts, pgbench_branches, pgbench_tellers, pgbench_history CASCADE;"
    
    if [[ "$DRY_RUN" == "true" ]]; then
        echo "[DRY-RUN] psql ... -c \"$cleanup_sql\""
    else
        PGPASSWORD="$PASSWORD" psql -h "$HOST" -p "$PORT" -U "$USER" -d "$DATABASE" -c "$cleanup_sql"
    fi
    
    echo "✅ Cleanup complete"
}

main() {
    parse_args "$@"
    check_pgbench
    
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
