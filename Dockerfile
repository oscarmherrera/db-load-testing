# Database Load Testing Toolkit
# Contains pgbench (PostgreSQL) and sysbench (MariaDB/MySQL)

FROM ubuntu:22.04

RUN apt-get update && apt-get install -y \
    postgresql-client \
    postgresql-contrib \
    sysbench \
    mysql-client \
    curl \
    jq \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app

COPY run-benchmark.sh pgbench-test.sh sysbench-test.sh ./
RUN chmod +x *.sh

# Create results directory
RUN mkdir -p /app/results

ENTRYPOINT ["/app/run-benchmark.sh"]
CMD ["--help"]
