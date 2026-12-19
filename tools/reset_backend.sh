
cd ui/backend
go build -o database-assessment-platform .

cd ../../

scripts/runtime/manage-stack.sh full
