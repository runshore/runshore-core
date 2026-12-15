# Build community New Relic nri-db from source.
FROM eclipse-temurin:11-jdk AS build

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        curl \
        git \
        unzip \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /build

# dbplat-sybase-stepb (15 Nov): one fixed nri-db commit -- upstream main, its last change (3 Dec 2022) --
# so every REGISTER builds the same collector, whatever happens upstream.
ARG NRI_DB_COMMIT=8eabf545964f6540914f762fec7e4e9af2a8df6c
RUN git init -q . \
    && git remote add origin https://github.com/newrelic-experimental/nri-db.git \
    && git fetch -q --depth 1 origin "${NRI_DB_COMMIT}" \
    && git checkout -q FETCH_HEAD

# Upstream declares Gradle 6.8.3 but does not contain gradle-wrapper.jar.
RUN curl -fsSLo /tmp/gradle-6.8.3-bin.zip \
        https://services.gradle.org/distributions/gradle-6.8.3-bin.zip \
    && unzip -q /tmp/gradle-6.8.3-bin.zip -d /opt \
    && rm /tmp/gradle-6.8.3-bin.zip

RUN /opt/gradle-6.8.3/bin/gradle clean installDist -x test


# Runtime image.
FROM eclipse-temurin:11-jre

WORKDIR /app/nri-db

COPY --from=build /build/build/install/nri-db/ /app/nri-db/

# Production Sybase jConnect JDBC driver.
COPY jconn42.jar /app/nri-db/lib/jconn42.jar

# Sybase monitoring query set.
COPY sybase-queries.json /app/nri-db/config/input_sybase.json

# Repository-managed logging configuration.
COPY logging.properties /app/nri-db/config/logging.properties

# nri-db runtime validation.
RUN mkdir -p /app/nri-db/config /app/nri-db/logs \
    && test -f /app/nri-db/config/logging.properties \
    && test -f /app/nri-db/config/input_sybase.json \
    && test -x /app/nri-db/bin/nri-db \
    && test -s /app/nri-db/lib/jconn42.jar

ENV CLASSPATH="/app/nri-db/lib/*"

CMD ["./bin/nri-db"]
