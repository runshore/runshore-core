# RunShore Sybase Java Client

A separate Spring Boot demonstration application connecting to SAP ASE
through the SAP jConnect JDBC driver.

## Components

- Java JDK 25
- Apache Maven
- Spring Boot
- SAP jConnect JDBC driver
- SAP ASE Customer Orders database

## Database separation

The application uses `runshore_app`.

The RunShore assessment database `assessmentdb` is kept separate and is
not modified by this application.

## Initial endpoints

- `GET /api/health` — check the ASE connection.
- `GET /api/orders` — retrieve Customer Orders.

## Setup

Run:

    bash tools/client-apps/sybase-java/setup-sybase-java.sh

The setup script retrieves the JDBC driver from the running licensed
Sybase ASE container, installs it into the local Maven repository and
builds the application.

Database provisioning and application startup are separate steps.
