#!/bin/bash
# Kubernetes Database Benchmark Helper
# Runs benchmarks against databases deployed in Kubernetes

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Default values
DB_TYPE=""
NAMESPACE="default"
SERVICE_NAME=""
LOCAL_PORT=""
PF_PID=""

show_help() {
    cat << EOF
Kubernetes Database Benchmark Helper

Usage: ./k8s-benchmark.sh <postgres|mariadb> [options]

This script:
1. Port-forwards to your database service in Kubernetes
2. Runs the appropriate benchmark
3. Cleans up the port-forward

Options:
  --namespace NS      Kubernetes namespace (default: default)
  --service SVC       Service name (auto-detected if not specified)
  --local-port PORT   Local port for forwarding (auto-assigned if not specified)
  
  All other options are passed to pgbench-test.sh or sysbench-test.sh

Examples:
  # Benchmark PostgreSQL in guardian namespace
  ./k8s-benchmark.sh postgres --namespace guardian --scale 10 --duration 60

  # Benchmark MariaDB with custom service name
  ./k8s-benchmark.sh mariadb --namespace database --service my-mariadb --rows 500000

EOF
    exit 0
}

cleanup() {
    if [[ -n "${PF_PID:-}" ]]; then
        echo ""
        echo "🔌 Stopping port-forward (PID: $PF_PID)..."
        kill "$PF_PID" 2>/dev/null || true
        wait "$PF_PID" 2>/dev/null || true
    fi
}

trap cleanup EXIT

find_postgres_service() {
    local ns="$1"
    # Try common PostgreSQL service names
    for svc in postgresql postgres guardian-db-rw guardian-db pgbouncer; do
        if kubectl get svc "$svc" -n "$ns" &>/dev/null; then
            echo "$svc"
            return 0
        fi
    done
    
    # Try to find by label
    local svc
    svc=$(kubectl get svc -n "$ns" -l app.kubernetes.io/name=postgresql -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || true)
    if [[ -n "$svc" ]]; then
        echo "$svc"
        return 0
    fi
    
    # Try CNPG cluster
    svc=$(kubectl get clusters.postgresql.cnpg.io -n "$ns" -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || true)
    if [[ -n "$svc" ]]; then
        echo "${svc}-rw"
        return 0
    fi
    
    return 1
}

find_mariadb_service() {
    local ns="$1"
    # Try common MariaDB/MySQL service names
    for svc in mariadb mysql galera; do
        if kubectl get svc "$svc" -n "$ns" &>/dev/null; then
            echo "$svc"
            return 0
        fi
    done
    
    # Try to find by label
    local svc
    svc=$(kubectl get svc -n "$ns" -l app.kubernetes.io/name=mariadb -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || true)
    if [[ -n "$svc" ]]; then
        echo "$svc"
        return 0
    fi
    
    return 1
}

get_service_port() {
    local ns="$1"
    local svc="$2"
    kubectl get svc "$svc" -n "$ns" -o jsonpath='{.spec.ports[0].port}' 2>/dev/null
}

get_db_credentials() {
    local ns="$1"
    local db_type="$2"
    
    local user=""
    local pass=""
    
    if [[ "$db_type" == "postgres" ]]; then
        # Try CNPG credentials
        if kubectl get secret guardian-db-credentials -n "$ns" &>/dev/null; then
            user=$(kubectl get secret guardian-db-credentials -n "$ns" -o jsonpath='{.data.username}' | base64 -d)
            pass=$(kubectl get secret guardian-db-credentials -n "$ns" -o jsonpath='{.data.password}' | base64 -d)
        # Try guardian-secrets
        elif kubectl get secret guardian-secrets -n "$ns" &>/dev/null; then
            local url
            url=$(kubectl get secret guardian-secrets -n "$ns" -o jsonpath='{.data.database-url}' | base64 -d 2>/dev/null || true)
            if [[ -n "$url" ]]; then
                user=$(echo "$url" | sed -n 's|.*://\([^:]*\):.*|\1|p')
                pass=$(echo "$url" | sed -n 's|.*://[^:]*:\([^@]*\)@.*|\1|p')
            fi
        # Try bitnami postgresql secret
        elif kubectl get secret postgresql -n "$ns" &>/dev/null; then
            user="postgres"
            pass=$(kubectl get secret postgresql -n "$ns" -o jsonpath='{.data.postgres-password}' | base64 -d 2>/dev/null || true)
        fi
    else
        # MariaDB
        if kubectl get secret mariadb -n "$ns" &>/dev/null; then
            user="root"
            pass=$(kubectl get secret mariadb -n "$ns" -o jsonpath='{.data.mariadb-root-password}' | base64 -d 2>/dev/null || true)
        fi
    fi
    
    echo "$user:$pass"
}

main() {
    if [[ $# -lt 1 ]]; then
        show_help
    fi
    
    DB_TYPE="$1"
    shift
    
    case "$DB_TYPE" in
        postgres|pg|postgresql) DB_TYPE="postgres" ;;
        mariadb|mysql|maria) DB_TYPE="mariadb" ;;
        -h|--help|help) show_help ;;
        *) echo "Error: Unknown database type '$DB_TYPE'"; exit 1 ;;
    esac
    
    # Parse k8s-specific args, collect rest for benchmark script
    local benchmark_args=()
    while [[ $# -gt 0 ]]; do
        case $1 in
            --namespace) NAMESPACE="$2"; shift 2 ;;
            --service) SERVICE_NAME="$2"; shift 2 ;;
            --local-port) LOCAL_PORT="$2"; shift 2 ;;
            *) benchmark_args+=("$1"); shift ;;
        esac
    done
    
    # Auto-detect service if not specified
    if [[ -z "$SERVICE_NAME" ]]; then
        echo "🔍 Detecting database service in namespace '$NAMESPACE'..."
        if [[ "$DB_TYPE" == "postgres" ]]; then
            SERVICE_NAME=$(find_postgres_service "$NAMESPACE") || {
                echo "Error: Could not find PostgreSQL service. Use --service to specify."
                exit 1
            }
        else
            SERVICE_NAME=$(find_mariadb_service "$NAMESPACE") || {
                echo "Error: Could not find MariaDB service. Use --service to specify."
                exit 1
            }
        fi
        echo "   Found: $SERVICE_NAME"
    fi
    
    # Get service port
    local svc_port
    svc_port=$(get_service_port "$NAMESPACE" "$SERVICE_NAME")
    if [[ -z "$svc_port" ]]; then
        svc_port=$([[ "$DB_TYPE" == "postgres" ]] && echo "5432" || echo "3306")
    fi
    
    # Determine local port
    if [[ -z "$LOCAL_PORT" ]]; then
        LOCAL_PORT=$((svc_port + 10000 + RANDOM % 1000))
    fi
    
    # Get credentials
    echo "🔐 Getting database credentials..."
    local creds
    creds=$(get_db_credentials "$NAMESPACE" "$DB_TYPE")
    local db_user="${creds%%:*}"
    local db_pass="${creds#*:}"
    
    if [[ -z "$db_user" ]]; then
        db_user=$([[ "$DB_TYPE" == "postgres" ]] && echo "postgres" || echo "root")
        echo "   Using default user: $db_user"
    else
        echo "   Found credentials for: $db_user"
    fi
    
    # Start port-forward
    echo "🔌 Starting port-forward: localhost:$LOCAL_PORT -> $SERVICE_NAME:$svc_port"
    kubectl port-forward "svc/$SERVICE_NAME" -n "$NAMESPACE" "$LOCAL_PORT:$svc_port" &
    PF_PID=$!
    sleep 3
    
    # Verify port-forward is running
    if ! kill -0 "$PF_PID" 2>/dev/null; then
        echo "Error: Port-forward failed to start"
        exit 1
    fi
    
    echo "   Port-forward running (PID: $PF_PID)"
    echo ""
    
    # Build benchmark command
    local script
    if [[ "$DB_TYPE" == "postgres" ]]; then
        script="$SCRIPT_DIR/pgbench-test.sh"
    else
        script="$SCRIPT_DIR/sysbench-test.sh"
    fi
    
    # Run benchmark
    "$script" run \
        --host localhost \
        --port "$LOCAL_PORT" \
        --user "$db_user" \
        --password "$db_pass" \
        "${benchmark_args[@]}"
}

main "$@"
