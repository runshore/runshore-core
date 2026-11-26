#!/bin/bash
set -e

echo "🛠️ Initializing AI RAG Automation Framework Setup..."

# 1. Create target directories if they don't exist
mkdir -p scripts
mkdir -p knowledge/qdrant_storage

# 2. Check for python dependencies
if ! command -v pip3 &> /dev/null; then
    echo "⚠️ Error: pip3 is not installed. Please install Python 3 and pip."
    exit 1
fi

echo "📦 Installing required RAG vector libraries..."
pip3 install -q qdrant-client langchain-text-splitters langchain-core

# 3. Secure script execution permissions
if [ -f "scripts/sync-rag-index.py" ]; then
    chmod +x scripts/sync-rag-index.py
    echo "✅ Scripts permissions validated successfully."
else
    echo "⚠️ Warning: Place scripts/sync-rag-index.py into the directory to finalize automation hooks."
fi

echo "🚀 Setup complete. To sync manually, execute: python3 scripts/sync-rag-index.py --target mongodb"

