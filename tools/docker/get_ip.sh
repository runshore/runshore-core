docker inspect mongodb-assessment \
> --format '{{range.NetworkSettings.Networks}}{{.IPAddress}}{{end}}'

172.17.0.3
