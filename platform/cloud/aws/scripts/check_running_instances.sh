aws ec2 describe-instances \
--region eu-west-2 \
--filters "Name=instance-state-name,Values=running" \
--query 'Reservations[*].Instances[*].[InstanceId,State.Name]' \
--output table
