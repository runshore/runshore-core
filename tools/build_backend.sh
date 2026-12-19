cd "$(git rev-parse --show-toplevel)"/ui/backend && \
go build -o ./database-assessment-platform . && \
echo "🟢 Backend rebuilt with Environment Control routes"
