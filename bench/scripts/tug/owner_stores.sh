#!/bin/bash
# usage: owner_stores.sh [store...]   Starts each data store as its image's own user on a fresh 755 Mac
# folder, with no chmod, and runs a write and read. Folders: trial/own/<store>.
export DOCKER_CONTEXT=tug
root=/Users/kratos/hehe/tug/trial/own
wait_for() {  # wait_for SECONDS COMMAND...
  local limit=$1; shift
  for i in $(seq 1 $limit); do "$@" >/dev/null 2>&1 && return 0; sleep 1; done
  return 1
}
fresh() { rm -rf $root/$1; mkdir -p $root/$1; chmod 755 $root/$1; }
report() {  # report STORE RESULT
  local dir=$root/$1
  local files=$(find $dir | wc -l | tr -d ' ')
  local xattrs=$(find $dir -print0 | xargs -0 xattr 2>/dev/null | grep -c user.containers.override_stat)
  local owners=$(find $dir -print0 | xargs -0 stat -f '%Su' | sort | uniq -c | tr '\n' ' ')
  local modes=$(find $dir -print0 | xargs -0 stat -f '%Lp' | sort | uniq -c | sort -rn | head -4 | tr '\n' ' ')
  echo "$2  $1  files=$files override_xattrs=$xattrs owners: $owners modes: $modes"
  [ "$2" = FAIL ] && docker logs --tail 8 ttb-own-$1 2>&1 | sed 's/^/      /' | cut -c1-200
  docker rm -f ttb-own-$1 >/dev/null 2>&1
}
run() { docker rm -f ttb-own-$1 >/dev/null 2>&1; docker run -d --name ttb-own-$1 "${@:2}" >/dev/null; }
verdict() { if "$@" >/dev/null 2>&1; then echo PASS; else echo FAIL; fi; }

kafka() {
  fresh kafka
  run kafka --memory 1g -e KAFKA_CFG_NODE_ID=0 -e KAFKA_CFG_PROCESS_ROLES=controller,broker \
    -e KAFKA_CFG_LISTENERS=PLAINTEXT://:9092,CONTROLLER://:9093 -e KAFKA_CFG_CONTROLLER_QUORUM_VOTERS=0@localhost:9093 \
    -e KAFKA_CFG_CONTROLLER_LISTENER_NAMES=CONTROLLER -v $root/kafka:/bitnami/kafka bitnamilegacy/kafka:latest
  wait_for 90 docker exec ttb-own-kafka kafka-topics.sh --bootstrap-server localhost:9092 --list
  smoke() {
    docker exec ttb-own-kafka kafka-topics.sh --bootstrap-server localhost:9092 --create --topic t1 &&
    docker exec ttb-own-kafka sh -c 'seq 1 100 | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic t1' &&
    [ "$(docker exec ttb-own-kafka kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic t1 --from-beginning --max-messages 100 --timeout-ms 20000 2>/dev/null | wc -l | tr -d ' ')" = 100 ]
  }
  report kafka $(verdict smoke)
}
elasticsearch() {
  fresh elasticsearch
  run elasticsearch --memory 2200m -e discovery.type=single-node -e xpack.security.enabled=false -e ES_JAVA_OPTS="-Xms512m -Xmx512m" \
    -v $root/elasticsearch:/usr/share/elasticsearch/data elasticsearch:8.17.0
  wait_for 120 docker exec ttb-own-elasticsearch curl -sf localhost:9200/_cluster/health
  smoke() {
    docker exec ttb-own-elasticsearch curl -sf -XPUT 'localhost:9200/t/_doc/1?refresh=true' -H 'Content-Type: application/json' -d '{"a":1}' &&
    docker exec ttb-own-elasticsearch curl -sf 'localhost:9200/t/_search?q=a:1' | grep -q '"value":1'
  }
  report elasticsearch $(verdict smoke)
}
cassandra() {
  fresh cassandra
  run cassandra --memory 2200m -e MAX_HEAP_SIZE=768M -e HEAP_NEWSIZE=128M -v $root/cassandra:/var/lib/cassandra cassandra:5.0.9
  wait_for 180 docker exec ttb-own-cassandra cqlsh -e 'describe keyspaces'
  smoke() {
    docker exec ttb-own-cassandra cqlsh -e "create keyspace k with replication={'class':'SimpleStrategy','replication_factor':1}; create table k.t (id int primary key, v text); insert into k.t (id,v) values (1,'x');" &&
    docker exec ttb-own-cassandra cqlsh -e 'select v from k.t where id=1' | grep -q ' x' &&
    docker exec ttb-own-cassandra nodetool flush
  }
  report cassandra $(verdict smoke)
}
minio() {
  fresh minio
  run minio --memory 1g -e MINIO_ROOT_USER=ttbadmin -e MINIO_ROOT_PASSWORD=ttbsecret123 -v $root/minio:/bitnami/minio/data bitnamilegacy/minio:2025.5.24
  wait_for 90 docker exec ttb-own-minio curl -sf localhost:9000/minio/health/live
  smoke() {
    docker exec ttb-own-minio sh -c 'mc alias set l http://localhost:9000 ttbadmin ttbsecret123 && mc mb -p l/ttb-bucket && echo hello > /tmp/o && mc cp /tmp/o l/ttb-bucket/o && mc cat l/ttb-bucket/o' | grep -q hello
  }
  report minio $(verdict smoke)
}
rabbitmq() {
  fresh rabbitmq
  run rabbitmq --memory 1g --hostname ttb-rabbit -v $root/rabbitmq:/var/lib/rabbitmq rabbitmq:4-alpine
  wait_for 90 docker exec ttb-own-rabbitmq rabbitmq-diagnostics -q check_running
  smoke() {
    docker exec ttb-own-rabbitmq rabbitmqctl -q add_vhost ttbv && docker exec ttb-own-rabbitmq rabbitmqctl -q list_vhosts | grep -q ttbv
  }
  report rabbitmq $(verdict smoke)
}
scylla() {
  fresh scylla
  run scylla --memory 2300m -v $root/scylla:/var/lib/scylla scylladb/scylla:2026.4 --smp 1 --memory 600M --reserve-memory 0M --overprovisioned 1 --developer-mode 1
  cql() { docker exec ttb-own-scylla sh -c 'cqlsh $(hostname -i) -e "$1"' _ "$1"; }
  wait_for 180 cql 'describe keyspaces'
  smoke() {
    cql "create keyspace k with replication={'class':'NetworkTopologyStrategy','replication_factor':1}; create table k.t (id int primary key, v text); insert into k.t (id,v) values (1,'x');" &&
    cql 'select v from k.t where id=1' | grep -q ' x' &&
    docker kill -s KILL ttb-own-scylla && docker start ttb-own-scylla && wait_for 180 cql 'select v from k.t where id=1' &&
    cql 'select v from k.t where id=1' | grep -q ' x'
  }
  report scylla $(verdict smoke)
}
postgres() {
  fresh postgres
  run postgres -e POSTGRES_PASSWORD=p -v $root/postgres:/var/lib/postgresql/data postgres:16.4
  wait_for 90 docker exec ttb-own-postgres sh -c 'pg_isready -U postgres && psql -U postgres -c "select 1"'
  smoke() { docker exec ttb-own-postgres psql -U postgres -qc 'create table t (a int); insert into t values (1)' && docker exec ttb-own-postgres psql -U postgres -tAc 'select a from t' | grep -qx 1; }
  report postgres $(verdict smoke)
}
mysql() {
  fresh mysql
  run mysql -e MYSQL_ROOT_PASSWORD=p -v $root/mysql:/var/lib/mysql mysql:8.4
  wait_for 120 docker exec ttb-own-mysql mysql -uroot -pp -e 'select 1'
  smoke() { docker exec ttb-own-mysql mysql -uroot -pp -e 'create database d; create table d.t (a int); insert into d.t values (1)' && docker exec ttb-own-mysql mysql -uroot -pp -N -e 'select a from d.t' | grep -qx 1; }
  report mysql $(verdict smoke)
}
mongo() {
  fresh mongo
  run mongo -v $root/mongo:/data/db mongo:7
  wait_for 90 docker exec ttb-own-mongo mongosh --quiet --eval 'db.runCommand({ping:1})'
  smoke() { docker exec ttb-own-mongo mongosh --quiet --eval 'db.t.insertOne({a:1}); print(db.t.countDocuments({a:1}))' | grep -qx 1; }
  report mongo $(verdict smoke)
}
redis() {
  fresh redis
  run redis -v $root/redis:/data redis:7.4 redis-server --appendonly yes
  wait_for 60 docker exec ttb-own-redis redis-cli ping
  smoke() { docker exec ttb-own-redis redis-cli set k v && docker exec ttb-own-redis redis-cli bgsave && sleep 2 && [ -s $root/redis/dump.rdb ]; }
  report redis $(verdict smoke)
}
for store in ${@:-kafka elasticsearch cassandra minio rabbitmq scylla postgres mysql mongo redis}; do $store; done
