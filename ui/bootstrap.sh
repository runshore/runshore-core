#!/usr/bin/env bash

set -Eeuo pipefail

echo
echo "=================================================="
echo " DATABASE ASSESSMENT PLATFORM UI"
echo "=================================================="
echo

###############################################################################
# GO
###############################################################################

if ! command -v go >/dev/null 2>&1
then
    brew install go
fi

###############################################################################
# NODE
###############################################################################

if ! command -v node >/dev/null 2>&1
then
    brew install node
fi

###############################################################################
# BACKEND
###############################################################################

mkdir -p ui/backend

cd ui/backend

if [ ! -f go.mod ]
then
    go mod init database-assessment-platform
fi

go get github.com/gin-gonic/gin

cat > main.go <<'GOEOF'
package main

import (
        "github.com/gin-gonic/gin"
)

func main() {

        r := gin.Default()

        r.GET("/health", func(c *gin.Context) {
                c.JSON(200, gin.H{
                        "status": "ok",
                })
        })

        r.Run(":8080")
}
GOEOF

###############################################################################
# FRONTEND
###############################################################################

cd ../frontend

if [ ! -f package.json ]
then
    npm create vite@latest . -- --template react
    npm install
fi

echo
echo "=================================================="
echo " BOOTSTRAP COMPLETE"
echo "=================================================="
echo
