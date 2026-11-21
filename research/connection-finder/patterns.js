// env-detect: one big regex that says which data store a config line points to.
//
// A line is `KEY=value` from a .env file, `KEY: value` from YAML or JSON, or
// `image: postgres:16` from a compose file. The regex is one alternation of
// branches. Each branch is a named group, and the first branch that matches
// wins, so the order below is the priority:
//
//   1. config   compose images and engine names (`provider = "postgresql"`)
//   2. ignore   things that look like data stores but are not (QStash)
//   3. scheme   the value's URL scheme (`postgres://`), whatever the key is
//   4. format   connection strings without a scheme (libpq, ADO.NET, ODBC)
//   5. host     the provider's host name (`*.neon.tech`, `*.upstash.io`)
//   6. port     the default port of an engine (`localhost:5432`)
//   7. token    a provider's key prefix (`sb_secret_`, `AKIA...`)
//   8. path     a database file (`./dev.db`)
//   9. key      the key name, when the value says nothing (`PGHOST`, `REDIS_PASSWORD`)
//
// The syntax is the common subset of JavaScript and Rust `regex` (the engine
// is Rust): no lookaround, no backreferences, no inline flags. JavaScript gets
// the `i` flag, Rust gets a `(?i)` prefix. Group names are unique, because
// neither engine allows a name twice.
//
// Loads as a classic <script> (playground.html) and as a CommonJS module (node).
(function (root) {
    "use strict";

    const W = String.raw`[A-Za-z0-9]+_`; //                     one word of a key, with its underscore
    const PRE = `(?:${W})*`; //                                 any prefix: NEXT_PUBLIC_, beta2_, EU_
    const MID = `(?:${W}){0,4}`; //                             up to four middle words: KV_[REST_API_]TOKEN
    const KEY = String.raw`[A-Za-z_][A-Za-z0-9_.-]*`; //        any key, dots for YAML (spring.datasource.url)
    const SEP = String.raw`["']?[ \t]*[=:][ \t]*["'\x60]?`; //  = or :, quotes around key and value
    const SCHEME = String.raw`(?:[a-z][a-z0-9+.-]*://)?`;
    const AUTH = String.raw`(?:[^\s/@"'\x60]*@)?`; //            user:password@
    const SUB = String.raw`(?:[a-z0-9-]+\.)*`; //               subdomains
    const END = String.raw`(?:[/:?#,;"'\x60\s]|$)`; //           where a host name stops
    const HOSTNAME = String.raw`(?:\[[0-9a-f:.]+\]|[a-z0-9.-]+)`;
    const DRIVER = String.raw`(?:jdbc:(?:tc:)?|r2dbc:(?:pool:)?)?`; // jdbc:postgresql, r2dbc:pool:postgresql
    const FILLED = String.raw`[^\s"'\x60]`; //                  a value that is not empty

    // Suffixes that every engine's keys share: REDIS_HOST, MONGO_PASSWORD, DB_NAME.
    const S = [
        "URL", "URI", "URLS", "DSN", "HOST", "HOSTNAME", "HOSTS", "SERVER", "SERVERS", "ADDR", "ADDRESS",
        "ENDPOINT", "ENDPOINTS", "NODE", "NODES", "PORT", "SOCKET", "SOCKET_PATH",
        "USER", "USERNAME", "LOGIN", "UID", "PASSWORD", "PASS", "PASSWD", "PWD", "SECRET", "API_KEY",
        "TOKEN", "AUTH_TOKEN", "ACCESS_TOKEN", "CREDENTIALS",
        "NAME", "DB", "DATABASE", "DBNAME", "DB_NAME", "SCHEMA", "CATALOG",
        "CONNECTION", "CONNECTION_STRING", "CONNECTION_URL", "CONNECTION_URI", "CONN", "CONN_STR",
        "CONN_STRING", "CONNSTR", "SSL", "SSLMODE", "SSL_MODE", "TLS", "CA", "CA_CERT", "CA_FILE", "CERT",
        "REGION", "CLUSTER", "INSTANCE",
    ].join("|");
    const STORE = [
        "BUCKET", "BUCKET_NAME", "BUCKETS", "ENDPOINT", "ENDPOINT_URL", "URL", "HOST", "PORT", "REGION",
        "ACCESS_KEY", "ACCESS_KEY_ID", "SECRET", "SECRET_KEY", "SECRET_ACCESS_KEY", "KEY_ID",
        "APPLICATION_KEY", "APPLICATION_KEY_ID", "ACCOUNT_ID", "ACCOUNT", "TOKEN", "API_TOKEN",
        "PUBLIC_URL", "CDN_URL", "FORCE_PATH_STYLE", "PATH_STYLE", "USE_SSL", "ROOT_USER",
        "ROOT_PASSWORD", "USER", "PASSWORD", "DOMAIN", "PREFIX",
    ].join("|");

    const branches = [];
    // `show` is the part that tells one branch from the next, for the playground's list.
    const add = (kind, via, src, eg, show) => branches.push({ kind, via, src, eg, show: show || src });
    // Value branches keep the value part apart, so the build can match KEY SEP once for all of them.
    const value = (kind, via, v, eg, show) => branches.push({ kind, via, v, src: `${KEY}${SEP}${v}`, eg, show: show || v });
    const scheme = (kind, alts, eg) =>
        value(kind, "scheme", String.raw`${DRIVER}(?:${alts})(?:\+[a-z0-9_]+)?://`, eg, `${alts}://`);
    const host = (kind, h, eg) => value(kind, "host", `${SCHEME}${AUTH}${SUB}(?:${h})${END}`, eg, h);
    const port = (kind, ports, eg) => value(kind, "port", `${SCHEME}${AUTH}${HOSTNAME}:(?:${ports})${END}`, eg, `:${ports}`);
    const key = (kind, core, suffix, eg) => add(kind, "key", `${PRE}(?:${core})_${MID}(?:${suffix})${SEP}${FILLED}`, eg, `${core}_ ${suffix}`);
    const exactKey = (kind, k, eg) => add(kind, "key", `${PRE}(?:${k})${SEP}${FILLED}`, eg, k);

    // ── 1. config: compose images and engine names ──────────────────────────
    // `image: postgres:16`, `image: ghcr.io/x/pgvector:pg16`, the last path segment decides.
    const images = {
        postgres: "postgres|postgresql|postgis|pgvector|timescaledb|timescaledb-ha|paradedb|cockroach|yugabyte|pglite",
        mysql: "mysql|mysql-server|mariadb|percona|percona-server|tidb",
        sqlserver: "mssql/server|mssql-server-linux|azure-sql-edge",
        oracle: "oracle-xe|oracle-free|database/free|database/enterprise|database/express",
        mongodb: "mongo|mongodb-community-server|mongodb-enterprise-server|mongodb-atlas-local|ferretdb",
        redis: "redis|redis-stack|redis-stack-server|valkey|keydb|dragonfly|garnet",
        memcached: "memcached",
        clickhouse: "clickhouse|clickhouse-server",
        cassandra: "cassandra|scylla",
        neo4j: "neo4j|memgraph",
        couchbase: "couchbase|couchbase-server",
        couchdb: "couchdb",
        arangodb: "arangodb",
        rethinkdb: "rethinkdb",
        elasticsearch: "elasticsearch",
        opensearch: "opensearch",
        meilisearch: "meilisearch",
        typesense: "typesense",
        qdrant: "qdrant",
        weaviate: "weaviate",
        chroma: "chroma",
        milvus: "milvus|milvus-standalone",
        influxdb: "influxdb",
        questdb: "questdb",
        surrealdb: "surrealdb",
        edgedb: "edgedb|gel",
        sqlite: "libsql-server|sqld",
        pocketbase: "pocketbase",
        s3: "minio|seaweedfs|garage",
        aws: "localstack",
        dynamodb: "dynamodb-local",
        azure_storage: "azurite",
        gcs: "fake-gcs-server",
        cosmosdb: "azure-cosmos-emulator",
        etcd: "etcd",
        consul: "consul",
        rabbitmq: "rabbitmq",
        kafka: "kafka|cp-kafka|cp-server|redpanda",
        nats: "nats",
        mqtt: "mosquitto|emqx",
        pulsar: "pulsar",
    };
    for (const [kind, names] of Object.entries(images)) {
        add(kind, "config", String.raw`image${SEP}(?:[a-z0-9.-]+(?::[0-9]+)?/)*(?:${names})(?:[:@"'\x60\s]|$)`,
            `image: ${names.split("|")[0]}:latest`, `image: ${names}`);
    }

    // `provider = "postgresql"` (Prisma), `dialect: "mysql"` (Drizzle, Sequelize),
    // `client: 'pg'` (Knex), `DB_CONNECTION=pgsql` (Laravel), `ENGINE: django.db.backends.postgresql`.
    const ENGINE_KEY = String.raw`(?:${PRE}(?:DB|DATABASE|TYPEORM|SQL)_(?:CONNECTION|DRIVER|TYPE|ENGINE|DIALECT|CLIENT|PROVIDER|ADAPTER|VENDOR)|provider|dialect|client|driver|adapter|engine|type|vendor)`;
    const engines = {
        postgres: String.raw`postgres|postgresql|pg|pgsql|psql|cockroachdb|pglite|neon-http|neon-serverless|vercel-postgres|postgres-js|node-postgres|aws-data-api-pg|django\.db\.backends\.postgresql(?:_psycopg2)?|django\.contrib\.gis\.db\.backends\.postgis`,
        mysql: String.raw`mysql|mysql2|mariadb|mysqli|pdo_mysql|planetscale|tidb|singlestore|django\.db\.backends\.mysql`,
        sqlite: String.raw`sqlite|sqlite3|better-sqlite3|libsql|turso|d1|d1-http|bun:sqlite|expo-sqlite|durable-sqlite|django\.db\.backends\.sqlite3`,
        sqlserver: String.raw`sqlserver|mssql|tedious|sqlsrv|mssql-django|django\.db\.backends\.mssql`,
        oracle: String.raw`oracle|oracledb|oci8|django\.db\.backends\.oracle`,
        mongodb: String.raw`mongodb|mongo|mongoose`,
    };
    for (const [kind, names] of Object.entries(engines)) {
        add(kind, "config", String.raw`${ENGINE_KEY}${SEP}(?:${names})(?:["'\x60\s,]|$)`,
            `provider = "${names.split("|")[1]}"`, `engine: ${names}`);
    }

    // ── 2. ignore: looks like a data store, is not ──────────────────────────
    host("ignore", String.raw`qstash[a-z0-9.-]*\.upstash\.io`, "QSTASH_URL=https://qstash.upstash.io");
    exactKey("ignore", String.raw`ELASTIC_APM_[A-Za-z0-9_]+|SENTRY_[A-Za-z0-9_]+`, "ELASTIC_APM_SERVER_URL=https://apm.example.com");

    // ── 3. scheme: the value says what it is ────────────────────────────────
    scheme("postgres", String.raw`postgres|postgresql|pgsql|pg|psql|postgis|timescale|timescaledb|cockroach|cockroachdb|yugabyte|yugabytedb|ecto|prisma\+postgres|pglite`,
        "DATABASE_URL=postgres://app:secret@localhost:5432/app");
    scheme("redshift", "redshift|redshift-serverless", "WAREHOUSE_URL=redshift://admin:secret@cluster.abc.us-east-1.redshift.amazonaws.com:5439/dev");
    scheme("mysql", "mysql|mysqlx|mysql2|mariadb|tidb|singlestore|memsql|vitess|planetscale|aurora-mysql|aurora",
        "DATABASE_URL=mysql://root:secret@127.0.0.1:3306/app");
    scheme("sqlserver", "sqlserver|mssql|tds|azuresql|azure-sql", "DATABASE_URL=sqlserver://localhost:1433;database=app");
    value("oracle", "scheme", String.raw`${DRIVER}oracle(?:\+[a-z0-9_]+)?:(?://|thin:|oci:)`, "ORACLE_URL=jdbc:oracle:thin:@//db.example.com:1521/ORCL");
    value("sqlite", "scheme", String.raw`${DRIVER}(?:sqlite3?|libsql|sqlitecloud)(?:\+[a-z0-9_]+)?:`, "DATABASE_URL=sqlite:///./app.db");
    value("duckdb", "scheme", String.raw`${DRIVER}(?:duckdb(?:\+[a-z0-9_]+)?:|motherduck:|md:[a-z_])`, "DUCKDB_URL=md:analytics");
    value("h2", "scheme", String.raw`jdbc:h2:`, "SPRING_DATASOURCE_URL=jdbc:h2:mem:testdb");
    scheme("mongodb", "mongodb|mongo", "MONGODB_URI=mongodb+srv://app:secret@cluster0.abcde.mongodb.net/app");
    scheme("redis", "redis|rediss|valkey|valkeys|redis-sentinel|redis-cluster|keydb|dragonfly", "REDIS_URL=rediss://default:secret@eu1-x.upstash.io:6379");
    scheme("memcached", "memcache|memcached", "MEMCACHE_URL=memcached://localhost:11211");
    scheme("clickhouse", "clickhouse|clickhouses|ch|chs", "CLICKHOUSE_URL=clickhouse://default:@localhost:9000/default");
    scheme("cassandra", "cassandra|scylla|scylladb|cql|astra", "CASSANDRA_URL=cassandra://localhost:9042/app");
    scheme("neo4j", "neo4j|bolt|memgraph", "NEO4J_URI=neo4j+s://abcd1234.databases.neo4j.io");
    scheme("couchbase", "couchbase|couchbases", "COUCHBASE_URL=couchbases://cb.abc.cloud.couchbase.com");
    scheme("couchdb", "couchdb|couch", "COUCH_URL=couchdb://admin:secret@localhost:5984");
    scheme("arangodb", "arangodb|arango", "ARANGO_URL=arangodb://root@localhost:8529");
    scheme("rethinkdb", "rethinkdb", "RETHINK_URL=rethinkdb://localhost:28015/app");
    scheme("elasticsearch", "elasticsearch|elastic|es", "SEARCH_URL=elasticsearch://elastic:secret@localhost:9200");
    scheme("opensearch", "opensearch", "SEARCH_URL=opensearch://admin:secret@localhost:9200");
    scheme("meilisearch", "meilisearch|meili", "SEARCH_URL=meilisearch://localhost:7700");
    scheme("typesense", "typesense", "SEARCH_URL=typesense://localhost:8108");
    scheme("influxdb", "influxdb|influx|influxdb2|flux", "METRICS_URL=influxdb://localhost:8086/metrics");
    scheme("surrealdb", "surrealdb|surreal|surrealkv|rocksdb|tikv", "SURREAL_URL=surrealdb://localhost:8000");
    scheme("edgedb", "edgedb|gel", "EDGEDB_DSN=edgedb://edgedb@localhost:5656/main");
    scheme("snowflake", "snowflake", "WAREHOUSE_URL=snowflake://user:secret@org-account/db/schema?warehouse=wh");
    scheme("bigquery", "bigquery|bq", "WAREHOUSE_URL=bigquery://my-project/my_dataset");
    scheme("databricks", "databricks", "WAREHOUSE_URL=databricks://token:dapi123@adb-1.azuredatabricks.net:443/default");
    scheme("trino", "trino|presto", "TRINO_URL=trino://user@trino.example.com:443/hive");
    scheme("druid", "druid", "DRUID_URL=druid://localhost:8082/druid/v2/sql");
    scheme("athena", "awsathena|athena", "ATHENA_URL=awsathena+rest://athena.us-east-1.amazonaws.com:443/default");
    scheme("hive", "hive|impala|sparksql", "HIVE_URL=hive://localhost:10000/default");
    scheme("db2", "db2|ibm_db_sa|ibmi", "DB2_URL=db2://db2inst1:secret@localhost:50000/sample");
    scheme("hana", "hana", "HANA_URL=hana://user:secret@hana.example.com:443");
    scheme("teradata", "teradata|teradatasql", "TD_URL=teradatasql://user:secret@td.example.com");
    scheme("vertica", "vertica", "VERTICA_URL=vertica://dbadmin@localhost:5433/vmart");
    scheme("firebird", "firebird|firebirdsql", "FB_URL=firebird://sysdba:masterkey@localhost/employee");
    scheme("etcd", "etcd|etcd3", "ETCD_URL=etcd://localhost:2379");
    scheme("consul", "consul", "CONSUL_URL=consul://localhost:8500");
    scheme("lancedb", "db|lancedb", "LANCEDB_URI=db://my-project");
    scheme("prisma_accelerate", "prisma", "DATABASE_URL=prisma://accelerate.prisma-data.net/?api_key=abc");
    scheme("dynamodb", "dynamodb", "TABLE_URL=dynamodb://us-east-1/users");
    scheme("s3", "s3|s3a|s3n|r2|b2|minio|oss|obs|cos|ibmcos|wasabi|spaces|tigris", "EXPORTS_PATH=s3://my-exports/2026/");
    scheme("gcs", "gs|gcs", "EXPORTS_PATH=gs://my-exports/2026/");
    scheme("azure_storage", "az|abfs|abfss|wasb|wasbs|adl|azure|azblob", "LAKE_PATH=abfss://lake@acct.dfs.core.windows.net/raw");
    scheme("cloudinary", "cloudinary", "CLOUDINARY_URL=cloudinary://123:secret@my-cloud");
    scheme("files", "sftp|ftp|ftps|scp|webdav|webdavs|smb|nfs|hdfs|webhdfs", "UPLOAD_URL=sftp://deploy@files.example.com:22/uploads");
    scheme("rabbitmq", "amqp|amqps|rabbitmq", "AMQP_URL=amqps://user:secret@rabbit.cloudamqp.com/vhost");
    scheme("activemq", "activemq|stomp|stomp\\+ssl", "BROKER_URL=stomp://localhost:61613");
    scheme("kafka", "kafka", "KAFKA_URL=kafka+ssl://broker.example.com:9093");
    scheme("nats", "nats|tls-nats", "NATS_URL=nats://localhost:4222");
    scheme("mqtt", "mqtt|mqtts", "MQTT_URL=mqtts://broker.hivemq.cloud:8883");
    scheme("pulsar", "pulsar", "PULSAR_URL=pulsar+ssl://pulsar.example.com:6651");
    scheme("sqs", "sqs", "QUEUE_URL=sqs://us-east-1/jobs");
    scheme("servicebus", "sb", "BUS_URL=sb://my-ns.servicebus.windows.net/");
    scheme("beanstalkd", "beanstalk|beanstalkd", "QUEUE_URL=beanstalk://localhost:11300");

    // ── 4. format: connection strings without a scheme ──────────────────────
    const PAIRS = String.raw`(?:[a-z ]+=[^;"'\x60]*;[ \t]*)*`; // ADO.NET and ODBC `Key=value;` pairs before the one that decides
    value("postgres", "format", String.raw`(?:(?:host|hostaddr|port|dbname|user|password|sslmode|sslrootcert|application_name|connect_timeout|options|target_session_attrs)=[^\s"'\x60]*[ \t]+)+(?:host|hostaddr|port|dbname|user|password|sslmode)=`,
        "PG_DSN=host=localhost port=5432 dbname=app user=app");
    value("mysql", "format", String.raw`[^\s@"'\x60]*@(?:tcp|unix)\(`, "MYSQL_DSN=app:secret@tcp(127.0.0.1:3306)/app?parseTime=true");
    value("postgres", "format", String.raw`${PAIRS}driver[ \t]*=[ \t]*\{?[^};"'\x60]*(?:postgres|psql)`, "ODBC_DSN=Driver={PostgreSQL Unicode};Server=localhost;Database=app;");
    value("mysql", "format", String.raw`${PAIRS}driver[ \t]*=[ \t]*\{?[^};"'\x60]*(?:mysql|mariadb)`, "ODBC_DSN=Driver={MySQL ODBC 8.0 Driver};Server=localhost;Database=app;");
    value("sqlserver", "format", String.raw`${PAIRS}driver[ \t]*=[ \t]*\{?[^};"'\x60]*(?:sql server|odbc driver [0-9]+|sqlncli|msodbcsql)`, "ODBC_DSN=Driver={ODBC Driver 18 for SQL Server};Server=tcp:x.database.windows.net,1433;");
    value("snowflake", "format", String.raw`${PAIRS}driver[ \t]*=[ \t]*\{?[^};"'\x60]*snowflake`, "ODBC_DSN=Driver={SnowflakeDSIIDriver};Server=org-acct.snowflakecomputing.com;");
    value("oracle", "format", String.raw`${PAIRS}driver[ \t]*=[ \t]*\{?[^};"'\x60]*oracle`, "ODBC_DSN=Driver={Oracle in OraClient19Home1};Dbq=ORCL;");
    value("db2", "format", String.raw`${PAIRS}driver[ \t]*=[ \t]*\{?[^};"'\x60]*(?:db2|ibm)`, "ODBC_DSN=Driver={IBM DB2 ODBC DRIVER};Database=sample;");
    // PHP PDO: `mysql:host=localhost;dbname=app`.
    value("mysql", "format", String.raw`mysql:(?:host|dbname|unix_socket|port)=`, "DB_DSN=mysql:host=localhost;dbname=app;charset=utf8mb4");
    value("postgres", "format", String.raw`pgsql:(?:host|dbname|port)=`, "DB_DSN=pgsql:host=localhost;port=5432;dbname=app");
    value("sqlserver", "format", String.raw`(?:sqlsrv|dblib|mssql):(?:server|host|database|dbname)=`, "DB_DSN=sqlsrv:Server=localhost;Database=app");
    value("oracle", "format", String.raw`oci:dbname=`, "DB_DSN=oci:dbname=//localhost:1521/ORCL");
    value("firebird", "format", String.raw`firebird:dbname=`, "DB_DSN=firebird:dbname=localhost:/var/lib/firebird/app.fdb");
    value("sqlite", "format", String.raw`${PAIRS}data source[ \t]*=[ \t]*[^;"'\x60]*\.(?:db|sqlite3?|db3)`, "ConnectionStrings__Default=Data Source=app.db");
    value("cosmosdb", "format", String.raw`${PAIRS}accountendpoint[ \t]*=[ \t]*https://[^;"'\x60]*documents\.azure\.com`, "COSMOS_CONNECTION_STRING=AccountEndpoint=https://acct.documents.azure.com:443/;AccountKey=abc==;");
    value("azure_storage", "format", String.raw`${PAIRS}(?:defaultendpointsprotocol|accountname|blobendpoint|usedevelopmentstorage|sharedaccesssignature)[ \t]*=`, "AZURE_STORAGE_CONNECTION_STRING=DefaultEndpointsProtocol=https;AccountName=acct;AccountKey=abc==;EndpointSuffix=core.windows.net");
    value("servicebus", "format", String.raw`${PAIRS}endpoint[ \t]*=[ \t]*sb://`, "SERVICEBUS_CONNECTION=Endpoint=sb://ns.servicebus.windows.net/;SharedAccessKeyName=Root;SharedAccessKey=abc=");
    value("postgres", "format", String.raw`${PAIRS}(?:host|hostname)[ \t]*=[^;"'\x60]*;`, "ConnectionStrings__Db=Host=localhost;Port=5432;Database=app;Username=app;Password=secret");
    value("sqlserver", "format", String.raw`${PAIRS}(?:initial catalog|trusted_connection|integrated security|trustservercertificate|multipleactiveresultsets|persist security info)[ \t]*=`, "ConnectionStrings__Db=Data Source=.\\SQLEXPRESS;Initial Catalog=App;Integrated Security=True");
    value("sqlserver", "format", String.raw`${PAIRS}(?:server|data source|address|addr|network address)[ \t]*=[ \t]*(?:tcp:|np:|lpc:|\(localdb\)|[^;"'\x60]*\\|[^;"'\x60]*,1433|[^;"'\x60]*database\.windows\.net)`, "ConnectionStrings__Db=Server=tcp:app.database.windows.net,1433;Database=app;");
    value("db", "format", String.raw`${PAIRS}(?:server|data source)[ \t]*=[^;"'\x60]*;`, "ConnectionStrings__Db=Server=localhost;Database=app;Uid=app;Pwd=secret;");
    value("questdb", "format", String.raw`(?:https?|tcps?)::addr=`, "QDB_CLIENT_CONF=http::addr=localhost:9000;");
    value("db", "format", String.raw`[^\s"'\x60]*/cloudsql/[a-z0-9-]+:[a-z0-9-]+:[a-z0-9-]+`, "INSTANCE_UNIX_SOCKET=/cloudsql/my-project:europe-west1:main");

    // ── 5. host: the provider's host name ───────────────────────────────────
    // Specific before general: Supabase Storage before the Supabase API, Upstash Vector before Upstash Redis.
    host("s3", String.raw`[a-z0-9]+\.supabase\.(?:co|in)/storage/v1`, "SUPABASE_S3_ENDPOINT=https://abcd.supabase.co/storage/v1/s3");
    host("postgres", String.raw`db\.[a-z0-9]+\.supabase\.(?:co|in)|pooler\.supabase\.(?:com|co)`, "SUPABASE_DB_HOST=db.abcd.supabase.co");
    host("supabase", String.raw`supabase\.(?:co|in)`, "NEXT_PUBLIC_SUPABASE_URL=https://abcd.supabase.co");
    host("upstash_vector", String.raw`[a-z0-9-]+-vector\.upstash\.io`, "UPSTASH_VECTOR_REST_URL=https://happy-cat-12345-us1-vector.upstash.io");
    host("upstash_search", String.raw`[a-z0-9-]+-search\.upstash\.io`, "UPSTASH_SEARCH_REST_URL=https://happy-cat-12345-us1-search.upstash.io");
    host("kafka", String.raw`[a-z0-9-]+-kafka\.upstash\.io`, "KAFKA_REST_URL=https://happy-cat-12345-eu1-kafka.upstash.io");
    // Prefixed labels: DigitalOcean `db-postgresql-nyc3-1234-do-user-1-0.b.db.ondigitalocean.com`, Aiven `pg-1a2b-proj.a.aivencloud.com`.
    const labelled = (kind, labels, domain, eg) => host(kind, String.raw`(?:${labels})-[a-z0-9-]+\.${SUB}${domain}`, eg);
    labelled("postgres", "db-postgresql", String.raw`db\.ondigitalocean\.com`, "DB_HOST=db-postgresql-nyc3-12345-do-user-1-0.b.db.ondigitalocean.com");
    labelled("mysql", "db-mysql", String.raw`db\.ondigitalocean\.com`, "DB_HOST=db-mysql-nyc3-12345-do-user-1-0.b.db.ondigitalocean.com");
    labelled("redis", "db-redis|db-valkey", String.raw`db\.ondigitalocean\.com`, "CACHE_HOST=db-valkey-nyc3-12345-do-user-1-0.b.db.ondigitalocean.com");
    labelled("mongodb", "db-mongodb", String.raw`(?:db|mongo)\.ondigitalocean\.com`, "MONGO_HOST=db-mongodb-nyc3-12345.mongo.ondigitalocean.com");
    labelled("opensearch", "db-opensearch", String.raw`db\.ondigitalocean\.com`, "SEARCH_HOST=db-opensearch-nyc3-12345-do-user-1-0.b.db.ondigitalocean.com");
    labelled("kafka", "db-kafka", String.raw`db\.ondigitalocean\.com`, "KAFKA_HOST=db-kafka-nyc3-12345-do-user-1-0.b.db.ondigitalocean.com");
    labelled("postgres", "pg", String.raw`aivencloud\.com`, "PG_HOST=pg-1a2b3c4d-myproject.a.aivencloud.com");
    labelled("mysql", "mysql", String.raw`aivencloud\.com`, "MYSQL_HOST=mysql-1a2b3c4d-myproject.a.aivencloud.com");
    labelled("redis", "redis|valkey", String.raw`aivencloud\.com`, "CACHE_HOST=valkey-1a2b3c4d-myproject.a.aivencloud.com");
    labelled("kafka", "kafka", String.raw`aivencloud\.com`, "KAFKA_HOST=kafka-1a2b3c4d-myproject.a.aivencloud.com");
    labelled("opensearch", "opensearch", String.raw`aivencloud\.com`, "SEARCH_HOST=opensearch-1a2b3c4d-myproject.a.aivencloud.com");
    labelled("clickhouse", "clickhouse", String.raw`aivencloud\.com`, "CH_HOST=clickhouse-1a2b3c4d-myproject.a.aivencloud.com");
    labelled("cassandra", "cassandra", String.raw`aivencloud\.com`, "CASS_HOST=cassandra-1a2b3c4d-myproject.a.aivencloud.com");
    labelled("influxdb", "influx", String.raw`aivencloud\.com`, "INFLUX_HOST=influx-1a2b3c4d-myproject.a.aivencloud.com");
    host("redis", String.raw`upstash\.io|redis-cloud\.com|redislabs\.com|redis\.cache\.windows\.net|redisenterprise\.cache\.azure\.net|cache\.amazonaws\.com|kv\.vercel-storage\.com|dragonflydb\.cloud|redis\.railway\.internal|[a-z0-9-]*-(?:redis|keyvalue)\.render\.com`,
        "KV_REST_API_URL=https://eu1-happy-cat-12345.upstash.io");
    host("postgres", String.raw`neon\.tech|neon\.build|postgres\.vercel-storage\.com|postgres\.database\.azure\.com|postgres\.database\.chinacloudapi\.cn|cockroachlabs\.cloud|tsdb\.cloud\.timescale\.com|timescale\.com|postgresbridge\.com|crunchydata\.com|[a-z0-9-]*-postgres\.render\.com|postgres\.railway\.internal|thenile\.dev|xata\.sh|db\.prisma\.io|ybdb\.io|yugabyte\.cloud|tembo\.io|elephantsql\.com|pgedge\.io`,
        "beta2_HOST=ep-cool-dawn-123456-pooler.us-east-1.aws.neon.tech");
    host("mysql", String.raw`psdb\.cloud|mysql\.database\.azure\.com|tidbcloud\.com|singlestore\.com|mysql\.railway\.internal|[a-z0-9-]*-mysql\.render\.com`,
        "DATABASE_HOST=aws.connect.psdb.cloud");
    host("sqlserver", String.raw`database\.windows\.net|sql\.azuresynapse\.net|database\.chinacloudapi\.cn|database\.usgovcloudapi\.net`, "SQL_SERVER=app.database.windows.net");
    host("mongodb", String.raw`mongodb\.net|mongo\.cosmos\.azure\.com|docdb(?:-elastic)?\.amazonaws\.com|mongodb\.railway\.internal`, "MONGO_HOST=cluster0.abcde.mongodb.net");
    host("cosmosdb", String.raw`documents\.azure\.com|cosmos\.azure\.com`, "COSMOS_ENDPOINT=https://acct.documents.azure.com:443/");
    host("sqlite", String.raw`turso\.io|turso\.tech|sqlite\.cloud|sqlitecloud\.io`, "TURSO_DATABASE_URL=https://app-marc.aws-eu-west-1.turso.io");
    host("clickhouse", String.raw`clickhouse\.cloud|altinity\.cloud|tinybird\.co|doublecloud\.(?:tech|com)`, "CLICKHOUSE_HOST=https://abc123.eu-west-1.aws.clickhouse.cloud:8443");
    host("cassandra", String.raw`astra\.datastax\.com|cassandra\.[a-z0-9-]+\.amazonaws\.com|scylladb\.com`, "ASTRA_DB_API_ENDPOINT=https://abc-us-east1.apps.astra.datastax.com");
    host("neo4j", String.raw`neo4j\.io|graphenedb\.com|memgraph\.cloud`, "GRAPH_URL=https://abcd1234.databases.neo4j.io");
    host("couchbase", String.raw`cloud\.couchbase\.com`, "CB_HOST=cb.abc.cloud.couchbase.com");
    host("couchdb", String.raw`cloudant\.com|cloudant\.appdomain\.cloud`, "COUCH_URL=https://acct.cloudant.com");
    host("arangodb", String.raw`arangodb\.cloud|arango\.ai`, "ARANGO_URL=https://abc.arangodb.cloud:8529");
    host("elasticsearch", String.raw`es\.io|elastic-cloud\.com|elastic\.cloud|found\.io|bonsai\.io|bonsaisearch\.net|searchly\.com|qbox\.io`, "ELASTIC_NODE=https://my-deploy.es.us-central1.gcp.cloud.es.io:443");
    host("opensearch", String.raw`es\.amazonaws\.com|aoss\.amazonaws\.com`, "SEARCH_ENDPOINT=https://search-app-abc.us-east-1.es.amazonaws.com");
    host("meilisearch", String.raw`meilisearch\.io|meilisearch\.com|meili\.dev`, "MEILI_HOST=https://ms-abc123.lon.meilisearch.io");
    host("typesense", String.raw`typesense\.net`, "SEARCH_HOST=abc.a1.typesense.net");
    host("algolia", String.raw`algolia\.net|algolianet\.com|algolia\.io`, "SEARCH_HOST=ABC123-dsn.algolia.net");
    host("qdrant", String.raw`qdrant\.io|qdrant\.tech`, "QDRANT_URL=https://abc.eu-central-1-0.aws.cloud.qdrant.io:6333");
    host("pinecone", String.raw`pinecone\.io`, "INDEX_HOST=https://docs-abc.svc.aped-4627-b74a.pinecone.io");
    host("weaviate", String.raw`weaviate\.network|weaviate\.cloud|weaviate\.io|semi\.network`, "VECTOR_URL=https://abc.c0.europe-west3.gcp.weaviate.cloud");
    host("chroma", String.raw`trychroma\.com`, "VECTOR_HOST=api.trychroma.com");
    host("milvus", String.raw`zillizcloud\.com|zilliz\.com`, "VECTOR_URI=https://in03-abc.serverless.gcp-us-west1.cloud.zilliz.com");
    host("turbopuffer", String.raw`turbopuffer\.com`, "VECTOR_URL=https://gcp-us-central1.turbopuffer.com");
    host("lancedb", String.raw`lancedb\.com`, "VECTOR_URL=https://my-db.us-east-1.api.lancedb.com");
    host("vespa", String.raw`vespa-cloud\.com|vespa-app\.cloud`, "VESPA_ENDPOINT=https://abc.vespa-app.cloud");
    host("influxdb", String.raw`influxdata\.com|influxdb\.io`, "METRICS_URL=https://eu-central-1-1.aws.cloud2.influxdata.com");
    host("dynamodb", String.raw`dynamodb\.(?:[a-z0-9-]+\.)?amazonaws\.com`, "TABLE_ENDPOINT=https://dynamodb.eu-west-3.amazonaws.com");
    host("firestore", String.raw`firebaseio\.com|firebasedatabase\.app|firestore\.googleapis\.com|datastore\.googleapis\.com`, "NEXT_PUBLIC_FIREBASE_DATABASE_URL=https://app-default-rtdb.firebaseio.com");
    host("gcs", String.raw`storage\.googleapis\.com|storage\.cloud\.google\.com|firebasestorage\.app|firebasestorage\.googleapis\.com|appspot\.com`, "NEXT_PUBLIC_FIREBASE_STORAGE_BUCKET=app.firebasestorage.app");
    host("s3", String.raw`s3[.-](?:[a-z0-9-]+\.)*amazonaws\.com(?:\.cn)?|r2\.cloudflarestorage\.com|r2\.dev|digitaloceanspaces\.com|backblazeb2\.com|wasabisys\.com|linodeobjects\.com|s3\.[a-z0-9-]+\.scw\.cloud|storage\.dev|tigris\.dev|storjshare\.io|filebase\.com|idrivee2(?:-[0-9]+)?\.com|cloud-object-storage\.appdomain\.cloud|objectstorage\.[a-z0-9-]+\.oraclecloud\.com|oss-[a-z0-9-]+\.aliyuncs\.com|cos\.[a-z0-9-]+\.myqcloud\.com|storage\.yandexcloud\.net|your-objectstorage\.com|contabostorage\.com|cellar-c2\.services\.clever-cloud\.com`,
        "S3_ENDPOINT=https://abc123.r2.cloudflarestorage.com");
    host("azure_storage", String.raw`(?:blob|dfs|file|queue|table)\.core\.windows\.net|blob\.storage\.azure\.net`, "AZURE_BLOB_URL=https://acct.blob.core.windows.net/uploads");
    host("vercel_blob", String.raw`blob\.vercel-storage\.com`, "BLOB_BASE_URL=https://abc.public.blob.vercel-storage.com");
    host("cloudinary", String.raw`cloudinary\.com`, "MEDIA_URL=https://res.cloudinary.com/my-cloud");
    host("uploadthing", String.raw`utfs\.io|ufs\.sh|uploadthing\.com`, "FILES_URL=https://abc.ufs.sh");
    host("bunny_storage", String.raw`storage\.bunnycdn\.com`, "BUNNY_STORAGE_HOST=storage.bunnycdn.com");
    host("convex", String.raw`convex\.cloud|convex\.site`, "NEXT_PUBLIC_CONVEX_URL=https://happy-cat-123.convex.cloud");
    host("fauna", String.raw`fauna\.com`, "FAUNA_ENDPOINT=https://db.fauna.com");
    host("hasura", String.raw`hasura\.app`, "GRAPHQL_URL=https://app.hasura.app/v1/graphql");
    host("appwrite", String.raw`appwrite\.io|appwrite\.global`, "APPWRITE_ENDPOINT=https://cloud.appwrite.io/v1");
    host("pocketbase", String.raw`pockethost\.io`, "PB_URL=https://app.pockethost.io");
    host("nhost", String.raw`nhost\.run`, "NHOST_BACKEND_URL=https://abc.eu-central-1.nhost.run");
    host("instantdb", String.raw`instantdb\.com`, "INSTANT_API=https://api.instantdb.com");
    host("snowflake", String.raw`snowflakecomputing\.(?:com|cn)`, "SNOWFLAKE_HOST=org-acct.snowflakecomputing.com");
    host("databricks", String.raw`cloud\.databricks\.com|azuredatabricks\.net|gcp\.databricks\.com`, "DATABRICKS_HOST=https://adb-123.4.azuredatabricks.net");
    host("bigquery", String.raw`bigquery\.googleapis\.com`, "BQ_ENDPOINT=https://bigquery.googleapis.com");
    host("redshift", String.raw`redshift(?:-serverless)?\.amazonaws\.com`, "WAREHOUSE_HOST=cluster.abc.us-east-1.redshift.amazonaws.com");
    host("athena", String.raw`athena\.[a-z0-9-]+\.amazonaws\.com`, "ATHENA_ENDPOINT=https://athena.eu-west-1.amazonaws.com");
    host("prisma_accelerate", String.raw`prisma-data\.net`, "ACCELERATE_URL=https://accelerate.prisma-data.net");
    host("rabbitmq", String.raw`cloudamqp\.com|lavinmq\.com|mq\.[a-z0-9-]+\.amazonaws\.com`, "BROKER_HOST=rabbit.rmq.cloudamqp.com");
    host("kafka", String.raw`confluent\.cloud|kafka\.[a-z0-9-]+\.amazonaws\.com|redpanda\.com|warpstream\.com`, "KAFKA_BOOTSTRAP=pkc-abc.eu-west-1.aws.confluent.cloud:9092");
    host("sqs", String.raw`sqs\.[a-z0-9-]+\.amazonaws\.com|queue\.amazonaws\.com`, "JOBS_QUEUE=https://sqs.eu-west-3.amazonaws.com/123456789012/jobs");
    host("servicebus", String.raw`servicebus\.windows\.net`, "BUS_HOST=ns.servicebus.windows.net");
    host("nats", String.raw`ngs\.global`, "NATS_HOST=connect.ngs.global");
    host("mqtt", String.raw`hivemq\.cloud|emqxsl\.com|iot\.[a-z0-9-]+\.amazonaws\.com`, "BROKER=abc.s1.eu.hivemq.cloud");
    host("pubsub", String.raw`pubsub\.googleapis\.com`, "PUBSUB_ENDPOINT=https://pubsub.googleapis.com");

    // ── 6. port: the default port of an engine ──────────────────────────────
    // Left out on purpose: 3000, 4000, 8000, 8080, 9000 (web servers, PHP-FPM and MinIO share them).
    port("supabase", "54321", "SUPABASE_URL=http://127.0.0.1:54321");
    port("postgres", "5432|5433|5434|6432|6543|54322|26257|8812", "DB_HOST=localhost:5432");
    port("redshift", "5439", "WAREHOUSE=warehouse.example.com:5439");
    port("mysql", "3306|3307|33060", "DB_ADDR=127.0.0.1:3306");
    port("sqlserver", "1433|1434", "SQL_ADDR=localhost:1433");
    port("oracle", "1521|1522", "ORA_ADDR=localhost:1521");
    port("mongodb", "27017|27018|27019", "MONGO_ADDR=localhost:27017");
    port("redis", "6379|6380|26379", "CACHE_ADDR=localhost:6379");
    port("memcached", "11211", "CACHE_SERVERS=localhost:11211");
    port("clickhouse", "8123|9440", "CH_ADDR=http://localhost:8123");
    port("cassandra", "9042|9142", "CONTACT_POINTS=localhost:9042");
    port("neo4j", "7687|7474|7473", "GRAPH_ADDR=localhost:7687");
    port("couchdb", "5984|6984", "COUCH_ADDR=http://localhost:5984");
    port("couchbase", "8091|11210|18091", "CB_ADDR=localhost:8091");
    port("arangodb", "8529", "ARANGO_ADDR=http://localhost:8529");
    port("rethinkdb", "28015", "RETHINK_ADDR=localhost:28015");
    port("elasticsearch", "9200|9243", "SEARCH_ADDR=http://localhost:9200");
    port("meilisearch", "7700", "SEARCH_ADDR=http://localhost:7700");
    port("typesense", "8108", "SEARCH_ADDR=http://localhost:8108");
    port("qdrant", "6333|6334", "VECTOR_ADDR=http://localhost:6333");
    port("milvus", "19530", "VECTOR_ADDR=localhost:19530");
    port("influxdb", "8086", "METRICS_ADDR=http://localhost:8086");
    port("etcd", "2379", "ETCD_ENDPOINTS=http://localhost:2379");
    port("consul", "8500", "CONSUL_ADDR=localhost:8500");
    port("rabbitmq", "5672|5671|15672", "BROKER_ADDR=localhost:5672");
    port("kafka", "9092|9093|9094|29092", "KAFKA_BROKERS=localhost:9092,localhost:9093");
    port("nats", "4222", "BUS_ADDR=localhost:4222");
    port("mqtt", "1883|8883", "BROKER_ADDR=localhost:1883");
    port("pulsar", "6650|6651", "PULSAR_ADDR=localhost:6650");

    // General hosts, after the ports: the engine is unknown unless the port told it.
    host("db", String.raw`rds\.amazonaws\.com(?:\.cn)?|rds\.[a-z0-9-]+\.amazonaws\.com|db\.ondigitalocean\.com|aivencloud\.com|rlwy\.net|sql\.goog|database\.cloud\.ovh\.net`,
        "RDS_HOSTNAME=app.abc123.eu-west-3.rds.amazonaws.com");

    // ── 7. token: a provider's key prefix ───────────────────────────────────
    value("aws", "token", String.raw`(?:AKIA|ASIA|AIDA|AROA|ANPA|ANVA)[A-Z0-9]{16}(?:["'\x60\s]|$)`, "MY_KEY=AKIAIOSFODNN7EXAMPLE");
    value("supabase", "token", String.raw`sb_(?:secret|publishable)_`, "SB_KEY=sb_secret_abc123");
    value("vercel_blob", "token", String.raw`vercel_blob_rw_`, "BLOB_TOKEN=vercel_blob_rw_abc_123");
    value("mysql", "token", String.raw`pscale_(?:pw|tkn|oauth)_`, "DB_PASS=pscale_pw_abc123");
    value("postgres", "token", String.raw`napi_[a-z0-9]{20,}|xau_[a-z0-9]{10,}`, "NEON_KEY=napi_abcdefghijklmnopqrstuvwxyz");
    value("pinecone", "token", String.raw`pcsk_`, "VECTOR_KEY=pcsk_abc_123");
    value("convex", "token", String.raw`(?:prod|dev|preview|project):[a-z0-9-]+\|`, "DEPLOY_KEY=prod:happy-cat-123|eyJ2abc");
    value("gcp", "token", String.raw`\{[ \t]*\\?"type\\?"[ \t]*:[ \t]*\\?"service_account|eyJ0eXBlIjoic2VydmljZV9hY2NvdW50|eyJ0eXBlIjogInNlcnZpY2VfYWNjb3Vu|ewogICJ0eXBlIjogInNlcnZpY2VfYWNjb3Vu`,
        `GCP_SA='{"type":"service_account","project_id":"app"}'`);

    // ── 8. path: a database file ────────────────────────────────────────────
    value("sqlite", "path", String.raw`(?:file:)?[^\s"'\x60?;]*\.(?:sqlite3?|db3?|s3db|sl3)(?:[?"'\x60\s]|$)|:memory:`, "DATABASE_URL=file:./dev.db");
    value("duckdb", "path", String.raw`[^\s"'\x60?;]*\.(?:duckdb|ddb)(?:[?"'\x60\s]|$)`, "WAREHOUSE=./data/analytics.duckdb");

    // ── 9. key: the key name, when the value says nothing ───────────────────
    // Providers first, then engines, then the general DB_ / DATABASE_ words last.
    exactKey("dynamodb", "AWS_ENDPOINT_URL_DYNAMODB", "AWS_ENDPOINT_URL_DYNAMODB=http://localhost:8000");
    exactKey("s3", "AWS_ENDPOINT_URL_S3", "AWS_ENDPOINT_URL_S3=http://localhost:9000");
    exactKey("aws", "AWS_(?:ACCESS_KEY_ID|SECRET_ACCESS_KEY|SESSION_TOKEN|REGION|DEFAULT_REGION|PROFILE|ENDPOINT_URL|ROLE_ARN|WEB_IDENTITY_TOKEN_FILE)", "AWS_SECRET_ACCESS_KEY=wJalrXUtnFEMI");
    key("supabase", "SUPABASE", "URL|API_URL|ANON_KEY|SERVICE_ROLE_KEY|SERVICE_KEY|SECRET_KEY|PUBLISHABLE_KEY|KEY|PROJECT_REF|PROJECT_ID|PROJECT_URL|JWT_SECRET|DB_PASSWORD|DB_URL|DIRECT_DB_URL|DATABASE_URL|ACCESS_TOKEN", "SUPABASE_SERVICE_ROLE_KEY=eyJhbGciOi");
    key("convex", "CONVEX", "URL|DEPLOYMENT|DEPLOY_KEY|SITE_URL|ADMIN_KEY", "CONVEX_DEPLOYMENT=dev:happy-cat-123");
    key("hasura", "HASURA|HASURA_GRAPHQL", "ENDPOINT|URL|ADMIN_SECRET|DATABASE_URL|METADATA_DATABASE_URL", "HASURA_GRAPHQL_ADMIN_SECRET=secret");
    key("appwrite", "APPWRITE", "ENDPOINT|PROJECT|PROJECT_ID|API_KEY|KEY|DATABASE_ID|BUCKET_ID|URL", "APPWRITE_PROJECT_ID=abc123");
    key("pocketbase", "POCKETBASE|PB", "URL|HOST|ADMIN_EMAIL|ADMIN_PASSWORD|TOKEN", "POCKETBASE_URL=http://127.0.0.1:8090");
    key("nhost", "NHOST", "SUBDOMAIN|REGION|BACKEND_URL|ADMIN_SECRET|URL", "NHOST_SUBDOMAIN=abc");
    key("instantdb", "INSTANT|INSTANTDB", "APP_ID|ADMIN_TOKEN", "NEXT_PUBLIC_INSTANT_APP_ID=abc-123");
    key("fauna", "FAUNA|FAUNADB", "SECRET|KEY|DOMAIN|ENDPOINT|URL|DB", "FAUNA_SECRET=fnAbc");
    key("prisma_accelerate", "PRISMA_ACCELERATE|ACCELERATE", "URL|API_KEY|KEY", "PRISMA_ACCELERATE_URL=${ACCELERATE}");
    key("postgres", "XATA", "API_KEY|BRANCH|DATABASE_URL|DB_URL|WORKSPACE", "XATA_BRANCH=main");
    key("postgres", "NEON", `${S}|API_KEY|PROJECT_ID|BRANCH_ID|BRANCH|ENDPOINT_ID|ROLE`, "NEON_PROJECT_ID=cool-dawn-123456");
    key("mysql", "PLANETSCALE|PSCALE", `${S}|ORG|BRANCH|SERVICE_TOKEN|SERVICE_TOKEN_ID|SERVICE_TOKEN_NAME`, "PLANETSCALE_ORG=marc");
    key("sqlite", "TURSO|LIBSQL|SQLITE|SQLITECLOUD|D1|CLOUDFLARE_D1", `${S}|AUTH_TOKEN|DATABASE_ID|DATABASE_NAME|PATH|FILE|DB_PATH|DB_FILE|ORG|ORGANIZATION|API_TOKEN|ID`, "TURSO_AUTH_TOKEN=eyJhbGci");
    exactKey("sqlite", "DB_FILE|DB_PATH|DATABASE_PATH|DATABASE_FILE|DATABASE_FILENAME|SQLITE_DB", "DB_PATH=/var/data/app");
    key("duckdb", "MOTHERDUCK|DUCKDB", "TOKEN|DATABASE|DB|PATH|FILE|URL", "MOTHERDUCK_TOKEN=eyJhbGci");
    key("cloudflare_kv", "CLOUDFLARE_KV|CF_KV|KV_NAMESPACE|WORKERS_KV", "ID|NAMESPACE_ID|NAMESPACE|BINDING", "KV_NAMESPACE_ID=abc123");
    key("upstash_vector", "UPSTASH_VECTOR", "REST_URL|REST_TOKEN|REST_READONLY_TOKEN|URL|TOKEN", "UPSTASH_VECTOR_REST_TOKEN=abc");
    key("upstash_search", "UPSTASH_SEARCH", "REST_URL|REST_TOKEN|REST_READONLY_TOKEN|URL|TOKEN", "UPSTASH_SEARCH_REST_TOKEN=abc");
    key("redis", "REDIS|REDISCLOUD|REDISTOGO|REDISGREEN|REDIS_TLS|UPSTASH_REDIS|KV|VALKEY|KEYDB|DRAGONFLY|ELASTICACHE|MEMORYSTORE|GARNET",
        `${S}|REST_URL|REST_TOKEN|REST_API_URL|REST_API_TOKEN|READ_ONLY_TOKEN|REST_API_READ_ONLY_TOKEN|TLS_URL|SENTINELS|SENTINEL_HOSTS|CLUSTER_NODES|PREFIX|KEY_PREFIX`, "CLOUD_REDIS_PASSWORD=secret");
    key("memcached", "MEMCACHE|MEMCACHED|MEMCACHIER|MEMCACHEDCLOUD", "SERVERS|SERVER|URL|HOST|PORT|USERNAME|PASSWORD", "MEMCACHIER_PASSWORD=secret");
    key("mongodb", "MONGO|MONGODB|MONGOHQ|MONGOLAB|DOCUMENTDB|DOCDB|FERRETDB", `${S}|AUTH_SOURCE|AUTHSOURCE|REPLICA_SET|INITDB_ROOT_USERNAME|INITDB_ROOT_PASSWORD|INITDB_DATABASE`, "MONGO_INITDB_ROOT_PASSWORD=secret");
    key("cosmosdb", "COSMOS|COSMOSDB|AZURE_COSMOS|AZURE_COSMOSDB", `${S}|KEY|ACCOUNT_KEY|PRIMARY_KEY|DATABASE_NAME|CONTAINER|CONTAINER_NAME`, "COSMOS_KEY=abc==");
    key("azure_storage", "AZURE_STORAGE|AZURE_BLOB|AZURE_BLOB_STORAGE|STORAGE_ACCOUNT|AZURE_TABLE", "CONNECTION_STRING|ACCOUNT|ACCOUNT_NAME|ACCOUNT_KEY|KEY|ACCESS_KEY|SAS_TOKEN|SAS|CONTAINER|CONTAINER_NAME|URL|ENDPOINT|NAME", "AZURE_STORAGE_ACCOUNT=acct");
    exactKey("vercel_blob", "BLOB_READ_WRITE_TOKEN|BLOB_STORE_ID|BLOB_BASE_URL|VERCEL_BLOB_[A-Za-z0-9_]+", "BLOB_READ_WRITE_TOKEN=${BLOB}");
    key("cloudinary", "CLOUDINARY", "URL|CLOUD_NAME|API_KEY|API_SECRET|UPLOAD_PRESET|FOLDER", "CLOUDINARY_API_SECRET=abc");
    key("uploadthing", "UPLOADTHING", "TOKEN|SECRET|APP_ID|URL", "UPLOADTHING_TOKEN=eyJhcGlLZXk");
    key("bunny_storage", "BUNNY|BUNNYCDN|BUNNY_STORAGE", "STORAGE_ZONE|STORAGE_ZONE_NAME|STORAGE_API_KEY|STORAGE_PASSWORD|STORAGE_REGION|STORAGE_HOST|ZONE|ZONE_NAME|API_KEY|PASSWORD", "BUNNY_STORAGE_ZONE=uploads");
    key("firestore", "FIREBASE|FIRESTORE|FIREBASE_ADMIN|FIREBASE_DATABASE", "PROJECT_ID|DATABASE_URL|DATABASE_ID|DATABASE|EMULATOR_HOST|PRIVATE_KEY|CLIENT_EMAIL|SERVICE_ACCOUNT|SERVICE_ACCOUNT_KEY|SERVICE_ACCOUNT_JSON|SERVICE_ACCOUNT_BASE64|CREDENTIALS|URL", "NEXT_PUBLIC_FIREBASE_PROJECT_ID=app-123");
    key("gcs", "GCS|GCP_STORAGE|GOOGLE_CLOUD_STORAGE|GOOGLE_STORAGE|CLOUD_STORAGE|FIREBASE_STORAGE", STORE, "GCS_BUCKET=uploads");
    exactKey("gcp", "GOOGLE_APPLICATION_CREDENTIALS(?:_JSON|_BASE64)?|GOOGLE_CLOUD_PROJECT|GCLOUD_PROJECT|GCP_PROJECT|GCP_PROJECT_ID|GOOGLE_PROJECT_ID|GCP_SERVICE_ACCOUNT(?:_KEY|_JSON)?|GOOGLE_SERVICE_ACCOUNT(?:_KEY|_JSON|_EMAIL)?|GCP_CREDENTIALS|GOOGLE_CREDENTIALS|GOOGLE_PRIVATE_KEY|GOOGLE_CLIENT_EMAIL",
        "GOOGLE_APPLICATION_CREDENTIALS=./service-account.json");
    key("dynamodb", "DYNAMO|DYNAMODB|AWS_DYNAMODB|DDB", "TABLE|TABLE_NAME|TABLES|TABLE_PREFIX|ENDPOINT|ENDPOINT_URL|URL|REGION|ACCESS_KEY_ID|SECRET_ACCESS_KEY|LOCAL_ENDPOINT", "DYNAMODB_TABLE=users");
    key("elasticsearch", "ELASTIC|ELASTICSEARCH|ES|ELASTIC_CLOUD|BONSAI|SEARCHLY|FOUNDELASTICSEARCH", `${S}|CLOUD_ID|API_KEY_ID|INDEX|INDEX_NAME|INDEX_PREFIX|CA_FINGERPRINT|CERT_FINGERPRINT`, "ELASTIC_CLOUD_ID=my-deploy:dXMtY2VudHJhbDE");
    key("opensearch", "OPENSEARCH|AOSS|AWS_OPENSEARCH", `${S}|INDEX|INDEX_NAME|INDEX_PREFIX|INITIAL_ADMIN_PASSWORD`, "OPENSEARCH_INITIAL_ADMIN_PASSWORD=secret");
    key("meilisearch", "MEILI|MEILISEARCH", `${S}|HTTP_ADDR|MASTER_KEY|KEY|ADMIN_KEY|SEARCH_KEY|INDEX|ENV`, "MEILI_MASTER_KEY=abc");
    key("typesense", "TYPESENSE", `${S}|PROTOCOL|ADMIN_API_KEY|SEARCH_ONLY_API_KEY|SEARCH_API_KEY|COLLECTION`, "TYPESENSE_ADMIN_API_KEY=abc");
    key("algolia", "ALGOLIA", "APP_ID|APPLICATION_ID|API_KEY|ADMIN_KEY|ADMIN_API_KEY|SEARCH_KEY|SEARCH_API_KEY|SEARCH_ONLY_API_KEY|WRITE_API_KEY|INDEX|INDEX_NAME", "NEXT_PUBLIC_ALGOLIA_APP_ID=ABC123");
    key("qdrant", "QDRANT", `${S}|KEY|GRPC_PORT|COLLECTION|COLLECTION_NAME|CLUSTER_URL`, "QDRANT_API_KEY=abc");
    key("pinecone", "PINECONE", "API_KEY|ENVIRONMENT|ENV|INDEX|INDEX_NAME|HOST|INDEX_HOST|NAMESPACE|PROJECT_ID|CONTROLLER_HOST|URL", "PINECONE_INDEX=docs");
    key("weaviate", "WEAVIATE", `${S}|KEY|SCHEME|GRPC_HOST|HTTP_HOST|CLUSTER_URL|REST_ENDPOINT|GRPC_ENDPOINT|CLASS|COLLECTION|INDEX`, "WEAVIATE_API_KEY=abc");
    key("chroma", "CHROMA|CHROMADB|CHROMA_SERVER", `${S}|TENANT|COLLECTION|COLLECTION_NAME|AUTH_CREDENTIALS|CLIENT_AUTH_CREDENTIALS|SERVER_HOST|SERVER_HTTP_PORT|PATH|PERSIST_DIRECTORY`, "CHROMA_DATABASE=main");
    key("milvus", "MILVUS|ZILLIZ", `${S}|COLLECTION|COLLECTION_NAME|CLOUD_URI|CLOUD_API_KEY`, "MILVUS_TOKEN=root:Milvus");
    key("lancedb", "LANCEDB|LANCE", "URI|URL|API_KEY|REGION|DB|PATH|TABLE|HOST_OVERRIDE", "LANCEDB_API_KEY=sk_abc");
    key("turbopuffer", "TURBOPUFFER|TPUF", "API_KEY|NAMESPACE|REGION|URL|BASE_URL", "TURBOPUFFER_API_KEY=tpuf_abc");
    key("vespa", "VESPA", "ENDPOINT|URL|CERT|KEY|TENANT|APPLICATION|CLOUD_SECRET_TOKEN", "VESPA_ENDPOINT=${VESPA}");
    key("cassandra", "ASTRA|ASTRA_DB|ASTRADB|CASSANDRA|SCYLLA|SCYLLADB|KEYSPACES|AWS_KEYSPACES|DATASTAX",
        `${S}|APPLICATION_TOKEN|API_ENDPOINT|KEYSPACE|NAMESPACE|DATABASE_ID|ID|SECURE_CONNECT_BUNDLE|SECURE_BUNDLE_PATH|CONTACT_POINTS|DATACENTER|LOCAL_DC|DC|COLLECTION`, "ASTRA_DB_APPLICATION_TOKEN=AstraCS:abc");
    key("neo4j", "NEO4J|NEO4J_AURA|AURA|MEMGRAPH", `${S}|AUTH|BOLT_URL|INSTANCEID|INSTANCENAME`, "NEO4J_PASSWORD=secret");
    key("couchbase", "COUCHBASE|CB|CAPELLA", `${S}|BUCKET|BUCKET_NAME|SCOPE|COLLECTION`, "COUCHBASE_BUCKET=app");
    key("couchdb", "COUCHDB|COUCH|CLOUDANT", `${S}|APIKEY`, "COUCHDB_PASSWORD=secret");
    key("arangodb", "ARANGO|ARANGODB", `${S}|ROOT_PASSWORD`, "ARANGO_ROOT_PASSWORD=secret");
    key("rethinkdb", "RETHINK|RETHINKDB", S, "RETHINKDB_HOST=localhost");
    key("surrealdb", "SURREAL|SURREALDB|SURREAL_DB", `${S}|NS|NAMESPACE`, "SURREAL_NS=app");
    key("edgedb", "EDGEDB|GEL", `${S}|INSTANCE|SECRET_KEY|BRANCH|CLIENT_TLS_SECURITY|CLOUD_PROFILE`, "EDGEDB_INSTANCE=marc/app");
    key("etcd", "ETCD", `${S}|ENDPOINTS|ROOT_PASSWORD`, "ETCD_ENDPOINTS=${ETCD}");
    key("consul", "CONSUL", `${S}|HTTP_ADDR|HTTP_TOKEN|DATACENTER`, "CONSUL_HTTP_TOKEN=abc");
    key("influxdb", "INFLUX|INFLUXDB|INFLUXDB_V2|INFLUXDB3|DOCKER_INFLUXDB_INIT", `${S}|ORG|ORGANIZATION|ORG_ID|BUCKET|ADMIN_TOKEN|MEASUREMENT`, "INFLUX_ORG=marc");
    key("questdb", "QUESTDB|QDB", `${S}|CLIENT_CONF|PG_USER|PG_PASSWORD`, "QUESTDB_HOST=localhost");
    key("clickhouse", "CLICKHOUSE|TINYBIRD", `${S}|HTTP_PORT|NATIVE_PORT|SECURE|HOST_URL|API_URL|API_HOST|KEY_ID|KEY_SECRET`, "CLICKHOUSE_PASSWORD=secret");
    key("snowflake", "SNOWFLAKE|SNOWSQL", `${S}|ACCOUNT|ACCOUNT_ID|ACCOUNT_IDENTIFIER|WAREHOUSE|ROLE|PRIVATE_KEY|PRIVATE_KEY_PATH|PRIVATE_KEY_PASSPHRASE|AUTHENTICATOR|ACCOUNTNAME|SCHEMANAME|WAREHOUSENAME|ROLENAME`, "SNOWFLAKE_WAREHOUSE=compute_wh");
    key("bigquery", "BIGQUERY|BQ|GCP_BIGQUERY|GOOGLE_BIGQUERY", "PROJECT|PROJECT_ID|DATASET|DATASET_ID|LOCATION|TABLE|TABLE_ID|CREDENTIALS|CREDENTIALS_JSON|KEYFILE|KEY_FILE|SERVICE_ACCOUNT|SERVICE_ACCOUNT_KEY|KEY|KEY_JSON", "BIGQUERY_DATASET=analytics");
    key("databricks", "DATABRICKS", "HOST|SERVER_HOSTNAME|HTTP_PATH|TOKEN|ACCESS_TOKEN|CLIENT_ID|CLIENT_SECRET|WAREHOUSE_ID|CATALOG|SCHEMA|CLUSTER_ID|ACCOUNT_ID|URL|WORKSPACE_URL", "DATABRICKS_HTTP_PATH=/sql/1.0/warehouses/abc");
    key("redshift", "REDSHIFT", `${S}|CLUSTER_ID|CLUSTER_IDENTIFIER|WORKGROUP|WORKGROUP_NAME|IAM_ROLE`, "REDSHIFT_WORKGROUP=default");
    key("athena", "ATHENA|AWS_ATHENA", "DATABASE|WORKGROUP|OUTPUT_LOCATION|S3_OUTPUT|S3_STAGING_DIR|CATALOG|REGION|RESULTS_BUCKET", "ATHENA_WORKGROUP=primary");
    key("trino", "TRINO|PRESTO|STARBURST", S, "TRINO_CATALOG=hive");
    key("druid", "DRUID", `${S}|BROKER_URL|ROUTER_URL|COORDINATOR_URL`, "DRUID_BROKER_URL=${DRUID}");
    key("hive", "HIVE|IMPALA|SPARK_THRIFT", S, "HIVE_HOST=localhost");
    key("db2", "DB2|IBM_DB2|DB2INST1", `${S}|INSTANCE`, "DB2INST1_PASSWORD=secret");
    key("hana", "HANA|SAP_HANA", S, "HANA_HOST=hana.example.com");
    key("teradata", "TERADATA|TD", S, "TERADATA_HOST=td.example.com");
    key("vertica", "VERTICA", S, "VERTICA_HOST=localhost");
    key("firebird", "FIREBIRD|ISC", S, "FIREBIRD_DATABASE=employee");
    key("rabbitmq", "RABBITMQ|RABBIT|AMQP|CLOUDAMQP|LAVINMQ", `${S}|VHOST|DEFAULT_USER|DEFAULT_PASS|DEFAULT_VHOST|ERLANG_COOKIE`, "RABBITMQ_DEFAULT_PASS=secret");
    key("kafka", "KAFKA|CONFLUENT|REDPANDA|MSK|UPSTASH_KAFKA|WARPSTREAM", `${S}|BROKERS|BROKER|BOOTSTRAP_SERVERS|BOOTSTRAP|SASL_USERNAME|SASL_PASSWORD|SASL_MECHANISM|SECURITY_PROTOCOL|API_SECRET|CLIENT_ID|GROUP_ID|TOPIC|REST_URL`, "KAFKA_BROKERS=${KAFKA}");
    key("nats", "NATS", `${S}|CREDS|NKEY|SEED|JWT`, "NATS_CREDS=/etc/nats/user.creds");
    key("mqtt", "MQTT|HIVEMQ|EMQX|MOSQUITTO", `${S}|BROKER|BROKER_URL|CLIENT_ID|TOPIC`, "MQTT_BROKER=${BROKER}");
    key("pulsar", "PULSAR", `${S}|SERVICE_URL|WEB_SERVICE_URL|TENANT|NAMESPACE|TOPIC`, "PULSAR_SERVICE_URL=${PULSAR}");
    key("sqs", "SQS|AWS_SQS", "QUEUE_URL|QUEUE|QUEUE_NAME|URL|ENDPOINT|REGION", "SQS_QUEUE_URL=${QUEUE}");
    key("servicebus", "SERVICEBUS|SERVICE_BUS|AZURE_SERVICEBUS|AZURE_SERVICE_BUS|EVENTHUB|EVENT_HUB|AZURE_EVENTHUB", `${S}|NAMESPACE|QUEUE|QUEUE_NAME|TOPIC|KEY|KEY_NAME|SHARED_ACCESS_KEY`, "SERVICEBUS_NAMESPACE=ns");
    key("pubsub", "PUBSUB|GCP_PUBSUB|GOOGLE_PUBSUB", "PROJECT|PROJECT_ID|TOPIC|SUBSCRIPTION|EMULATOR_HOST|ENDPOINT", "PUBSUB_EMULATOR_HOST=localhost:8085");
    key("activemq", "ACTIVEMQ|ARTEMIS|STOMP", `${S}|BROKER_URL`, "ACTIVEMQ_BROKER_URL=${MQ}");
    key("beanstalkd", "BEANSTALK|BEANSTALKD", S, "BEANSTALKD_HOST=localhost");
    key("files", "SFTP|FTP|FTPS|WEBDAV|SMB|NFS|HDFS", `${S}|ROOT|PATH|PRIVATE_KEY|KEY|DIR|DIRECTORY|REMOTE_PATH`, "SFTP_HOST=files.example.com");
    key("s3", "S3|R2|B2|SPACES|DO_SPACES|MINIO|WASABI|TIGRIS|OBJECT_STORAGE|OBJECT_STORE|STORJ|LINODE_OBJECT|SCALEWAY_S3|SUPABASE_S3|BUCKETEER|CELLAR|BACKBLAZE|FILEBASE|IDRIVE|CONTABO",
        STORE, "R2_ACCOUNT_ID=abc123");
    key("s3", "STORAGE", "BUCKET|BUCKET_NAME|ENDPOINT|ENDPOINT_URL|ACCESS_KEY|ACCESS_KEY_ID|SECRET_KEY|SECRET_ACCESS_KEY|REGION|FORCE_PATH_STYLE", "STORAGE_ENDPOINT=http://localhost:9000");
    exactKey("s3", "BUCKET|BUCKET_NAME|BUCKET_ID", "EXPORTS_BUCKET=my-exports");
    exactKey("sqlserver", "SA_PASSWORD|MSSQL_SA_PASSWORD|MSSQL_PID", "MSSQL_SA_PASSWORD=Secret123!");
    key("sqlserver", "MSSQL|SQLSERVER|SQL_SERVER|AZURE_SQL|AZURESQL|SYNAPSE", `${S}|INSTANCE_NAME|ENCRYPT|TRUST_SERVER_CERTIFICATE`, "MSSQL_HOST=localhost");
    exactKey("sqlserver", "SQLCONNSTR_[A-Za-z0-9_]+|SQLAZURECONNSTR_[A-Za-z0-9_]+", "SQLAZURECONNSTR_Default=${CONN}");
    exactKey("mysql", "MYSQLCONNSTR_[A-Za-z0-9_]+", "MYSQLCONNSTR_Default=${CONN}");
    exactKey("postgres", "POSTGRESQLCONNSTR_[A-Za-z0-9_]+", "POSTGRESQLCONNSTR_Default=${CONN}");
    key("oracle", "ORACLE|ORACLEDB|OCI_DB|AUTONOMOUS_DB", `${S}|SID|SERVICE_NAME|CONNECT_STRING|CONNECTSTRING|TNS_ADMIN|TNSNAMES|WALLET_LOCATION|WALLET_PASSWORD|PWD`, "ORACLE_SERVICE_NAME=ORCLPDB1");
    exactKey("oracle", "TNS_ADMIN|ORACLE_SID|ORACLE_HOME|ORACLE_PWD", "TNS_ADMIN=/opt/oracle/wallet");
    key("mysql", "MYSQL|MARIADB|MYSQLX|AURORA_MYSQL|TIDB|SINGLESTORE|MEMSQL|PERCONA|VITESS",
        `${S}|ROOT_PASSWORD|RANDOM_ROOT_PASSWORD|ALLOW_EMPTY_PASSWORD|ROOT_HOST|UNIX_PORT|TCP_PORT|SOCK`, "MYSQL_ROOT_PASSWORD=secret");
    exactKey("postgres", "PG(?:HOST|HOSTADDR|PORT|DATABASE|USER|PASSWORD|PASSFILE|SERVICE|SERVICEFILE|SSLMODE|SSLCERT|SSLKEY|SSLROOTCERT|OPTIONS|APPNAME|CONNECT_TIMEOUT|TARGETSESSIONATTRS|CHANNELBINDING|GSSENCMODE)|PGBOUNCER_[A-Za-z0-9_]+",
        "PGPASSWORD=secret");
    key("postgres", "POSTGRES|POSTGRESQL|PG|PSQL|PGSQL|PGBOUNCER|SUPAVISOR|TIMESCALE|TIMESCALEDB|COCKROACH|COCKROACHDB|CRDB|YUGABYTE|YSQL|RDS_POSTGRES|AURORA_POSTGRES|CLOUDSQL_POSTGRES|ALLOYDB|PGVECTOR|PARADEDB|NILE|PRISMA_POSTGRES",
        `${S}|INITDB_ARGS|HOST_AUTH_METHOD|POOLING|NON_POOLING|UNPOOLED|NO_SSL|PRISMA_URL|SSLROOTCERT|SSLCERT|SSLKEY`, "MYPLAYGROUND_POSTGRES_USER=default");
    exactKey("db", "INSTANCE_CONNECTION_NAME|CLOUD_SQL_CONNECTION_NAME|CLOUDSQL_CONNECTION_NAME|INSTANCE_UNIX_SOCKET|DB_SOCKET_PATH|CLOUD_SQL_INSTANCE", "INSTANCE_CONNECTION_NAME=proj:europe-west1:main");
    exactKey("db", "DIRECT_URL|DIRECT_DATABASE_URL|POOLED_URL|POOLER_URL|SHADOW_DATABASE_URL|CONNECTIONSTRINGS__[A-Za-z0-9_]+|CUSTOMCONNSTR_[A-Za-z0-9_]+|DATABASE|DBNAME|DB_NAME",
        "beta2_DATABASE=verceldb");
    key("db", "[A-Za-z0-9]*DB|[A-Za-z0-9]*DATABASE|DATASOURCE|DATA_SOURCE|JDBC|R2DBC|SQL|RDBMS|RDS|AURORA|CLOUDSQL|CLOUD_SQL|PRIMARY_DB|REPLICA_DB|READ_REPLICA|WRITER_DB|READER_DB|TYPEORM|KNEX|SEQUELIZE|PRISMA|DRIZZLE|KYSELY|MIKRO_ORM|ECTO",
        `${S}|URL_NON_POOLING|NON_POOLING|UNPOOLED|POOL_URL|DIRECT_URL|JDBC_URL|REPLICA_URL|READ_URL|WRITE_URL`, "SPRING_DATASOURCE_USERNAME=app");
    add("db", "key", `DSN${SEP}${FILLED}`, "DSN=${DSN}");

    // ── Build ──────────────────────────────────────────────────────────────
    const seen = {};
    for (const b of branches) {
        if (b.via === "format") b.show = b.show.split(PAIRS).join("");
        const base = `${b.kind}_${b.via}`;
        seen[base] = (seen[base] || 0) + 1;
        b.name = seen[base] === 1 ? base : `${base}_${seen[base]}`;
    }

    const LINE = String.raw`^[ \t]*(?:-[ \t]*)?(?:export[ \t]+)?["']?`;
    // A run of value branches becomes KEY SEP (?:v1|v2|...): same matches, one key scan instead of hundreds.
    function build(list) {
        const parts = [];
        let run = [];
        const flush = () => {
            if (run.length) parts.push(`${KEY}${SEP}(?:${run.map((b) => `(?<${b.name}>${b.v})`).join("|")})`);
            run = [];
        };
        for (const b of list) {
            if (b.v) run.push(b);
            else { flush(); parts.push(`(?<${b.name}>${b.src})`); }
        }
        flush();
        return `${LINE}(?:${parts.join("|")})`;
    }
    const source = build(branches);

    // KEY=value split for display. The classifier does not need it.
    const PAIR = /^[ \t]*(?:-[ \t]*)?(?:export[ \t]+)?["']?([A-Za-z_][A-Za-z0-9_.-]*)["']?[ \t]*[=:][ \t]*(.*)$/;

    // ponytail: JavaScript runs the one regex as ordered pieces of 20 branches. V8 is slow to compile a
    // 75 KB pattern to native code (7 s against 0.1 s on 7,700 lines). Every piece is anchored at the same
    // start, so trying them in order gives the exact result of the single alternation. Rust uses `rustSource`.
    const pieces = (list) => {
        const out = [];
        for (let i = 0; i < list.length; i += 20) out.push(new RegExp(build(list.slice(i, i + 20)), "i"));
        return out;
    };

    function classify(line, regexes = compiled) {
        let m = null;
        for (const re of regexes) if ((m = re.exec(line))) break;
        if (!m) return null;
        const name = Object.keys(m.groups).find((k) => m.groups[k] !== undefined);
        const branch = branches.find((b) => b.name === name);
        const pair = PAIR.exec(line);
        let raw = pair ? pair[2].trim() : "";
        const q = raw[0];
        if ((q === '"' || q === "'" || q === "`") && raw.lastIndexOf(q) > 0) raw = raw.slice(1, raw.lastIndexOf(q));
        else raw = raw.replace(/[ \t]+#.*$/, "");
        return { kind: branch.kind, via: branch.via, name, key: pair ? pair[1] : "", value: raw };
    }

    // Names and addresses only: hide passwords, query strings and secret values.
    const ADDRESS_KEY = /(?:HOST|HOSTNAME|HOSTS|SERVER|SERVERS|PORT|REGION|BUCKET|BUCKET_NAME|DATABASE|DB|DBNAME|DB_NAME|NAME|ENDPOINT|ENDPOINT_URL|URL|URI|ADDR|ADDRESS|NODES?|BROKERS?|INDEX|COLLECTION|ORG|PROJECT|PROJECT_ID|WAREHOUSE|SCHEMA|CATALOG|DATASET|TABLE|TABLE_NAME|NAMESPACE|ACCOUNT|ACCOUNT_NAME|ACCOUNT_ID|ZONE|CLOUD_NAME|SUBDOMAIN|DEPLOYMENT|INSTANCE|CONTACT_POINTS|ENDPOINTS|CLUSTER|BRANCH|WORKGROUP|SID|SERVICE_NAME|image|provider|dialect|client|driver|engine|type)$/i;
    function mask(key, value) {
        if (!value) return "";
        const url = /^([a-z][a-z0-9+.:-]*:\/\/)([^/@\s]*@)?([^/?#\s]*)([^?#\s]*)/i.exec(value);
        if (url) {
            const user = url[2] ? url[2].replace(/:[^@]*@$/, ":••••@") : "";
            return `${url[1]}${user}${url[3]}${url[4]}${value.length > url[0].length ? "?…" : ""}`;
        }
        // Connection strings (two Key=value pairs, or a Go `user:pass@tcp(...)`) keep their shape, secrets hidden.
        if (/[a-z_ ]+\s*=\s*[^;\s]*[;\s]+[a-z_ ]+\s*=/i.test(value) || /@(?:tcp|unix)\(/.test(value)) {
            return value
                .replace(/\b(password|pwd|passwd|pass|accountkey|sharedaccesskey|sharedaccesssignature|secret|token|apikey|api_key)(\s*=\s*)[^;\s&]*/gi, "$1$2••••")
                .replace(/^([^:@\s=;]*):[^@\s]*@/, "$1:••••@");
        }
        if (value.startsWith("${") || ADDRESS_KEY.test(key)) return value;
        return `•••• ${value.length} chars`;
    }

    const compiled = pieces(branches);
    // For Rust's RegexSet: one anchored pattern per branch, the lowest index that matches wins.
    // Same answers as the one regex, 50 times faster, because a set needs no capture groups.
    const setSource = () => branches.map((b) => `${b.name}\t(?i)${LINE}(?:${b.src})`).join("\n");
    const api = { branches, source, rustSource: `(?i)${source}`, setSource, build, pieces, compiled, classify, mask };
    if (typeof module === "object" && module.exports) module.exports = api;
    else root.EnvDetect = api;
})(typeof globalThis !== "undefined" ? globalThis : this);
