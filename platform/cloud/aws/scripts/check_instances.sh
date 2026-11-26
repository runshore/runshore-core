aws ec2 describe-instances \
--region eu-west-2 \
--filters "Name=instance-state-name,Values=running,pending,stopping,stopped" \
--query 'Reservations[*].Instances[*].[InstanceId,State.Name]' \
--output table
