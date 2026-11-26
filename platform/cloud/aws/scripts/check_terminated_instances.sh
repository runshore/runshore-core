aws ec2 describe-instances \
--region eu-west-2 \
--query 'Reservations[*].Instances[*].[InstanceId,State.Name]' \
--output table
